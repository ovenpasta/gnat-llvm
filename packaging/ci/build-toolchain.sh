#!/bin/sh
#  Build GNAT-LLVM from a fresh gnat-llvm checkout, linked statically
#  against the LLVM from build-llvm.sh, plus its runtimes.
#
#  Usage: build-toolchain.sh STEP...    (run from the gnat-llvm checkout root)
#
#  Steps:
#    sources   fetch GCC (+ local patches), llvm-bindings, adawebpack and
#              bb-runtimes, and create the symlinks llvm-interface expects
#    compiler  build llvm-gnat1 / llvm-gcc / tools and the native runtime
#    wasm      build all wasm32 runtimes (needs EMCC, WASI_SYSROOT)
#    android   build the Android runtimes (needs ANDROID_NDK)
#
#  Environment:
#    LLVM_PREFIX          static LLVM install (required for all but sources)
#    GCC_TAG              default releases/gcc-16.1.0
#    ADAWEBPACK_REPO/REF  default ovenpasta/adawebpack master
#    BB_RUNTIMES_REPO/REF default ovenpasta/bb-runtimes gnat-fsf-15
#    EMCC                 emcc driver (wasm step)
#    WASI_SYSROOT         wasi-libc sysroot (wasm step)
#    ANDROID_NDK          Android NDK, r30 (android step)
#    ANDROID_ABIS         default "arm64-v8a armeabi-v7a x86_64"
#    JOBS                 parallel jobs

set -eu

ROOT=$PWD
LI=$ROOT/llvm-interface
GCC_TAG=${GCC_TAG:-releases/gcc-16.1.0}
ADAWEBPACK_REPO=${ADAWEBPACK_REPO:-https://github.com/ovenpasta/adawebpack.git}
ADAWEBPACK_REF=${ADAWEBPACK_REF:-master}
BB_RUNTIMES_REPO=${BB_RUNTIMES_REPO:-https://github.com/ovenpasta/bb-runtimes.git}
BB_RUNTIMES_REF=${BB_RUNTIMES_REF:-gnat-fsf-15}
JOBS=${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}

clone () {   # clone REPO REF DIR
   if [ ! -d "$3" ]; then
      git clone --depth 1 --branch "$2" "$1" "$3"
   fi
}

step_sources () {
   clone https://github.com/gcc-mirror/gcc.git "$GCC_TAG" "$LI/gcc"
   for p in gcc-16-repinfo-accessors gcc-16-allow-reraise-no-propagation \
            gcc-16-wasm-eh-raise-gcc \
            gcc-16-configurable-rts-library-finalization \
            gcc-16-android-aarch64-signal-pc gcc-16-arm-clang-unwind-h \
            gcc-16-android-exetim-librt gcc-16-android-sysdep \
            gcc-16-arm-clang-raise-gcc gcc-16-android-arm-dorepr \
            gcc-16-android-abort-signal gcc-16-android-x86_64 \
            gcc-16-foreign-thread-tasks; do
      git -C "$LI/gcc" apply "$LI/patches/$p.patch"
   done
   ln -sfn gcc/gcc/ada "$LI/gnat_src"

   clone https://github.com/AdaCore/llvm-bindings.git llvm-21 \
     "$ROOT/llvm-bindings"

   clone "$ADAWEBPACK_REPO" "$ADAWEBPACK_REF" "$LI/adawebpack_src"
   ln -sfn adawebpack_src/source/rtl/Makefile.target "$LI/Makefile.target"

   clone "$BB_RUNTIMES_REPO" "$BB_RUNTIMES_REF" "$LI/bb-runtimes"
   ln -sfn bb-runtimes/gnat_rts_sources/include/rts-sources "$LI/rts-sources"
}

llvm_make () {
   #  llvm_target is the default target triple, and names the directory of
   #  the native runtime.  It follows GNAT's spelling of the host
   #  (gcc -dumpmachine), not LLVM's: gprconfig only knows an archiver for
   #  e.g. "aarch64-linux-gnu", and with "aarch64-unknown-linux-gnu" gprbuild
   #  silently skips libgnat.a.
   case $(uname -s) in
      Darwin)
         #  The oldest macOS that the compiler, the tools and the native
         #  runtime are built for.  GNAT's gcc and clang build for the macOS
         #  they run on unless they are told otherwise.  The compiler has the
         #  runtime of the GNAT that builds it, which GNAT-FSF-builds makes
         #  for macOS 15, so an older one makes no sense.  Darwin 24 is
         #  macOS 15.
         export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-15.0}
         HOST_TARGET=$(uname -m | sed s/arm64/aarch64/)-apple-darwin24
         #  An LLVM that we built does not know where the SDK is, as Apple's
         #  does.  This tells its clang, and GNAT's gcc.
         #
         #  GNAT's gcc links with ld-classic if xcrun finds one.  Xcode 27 has
         #  none, and xcrun then finds the one of the Command Line Tools,
         #  which may be too old to read the SDK of Xcode: take the SDK from
         #  where the linker is.
         if [ -z "${SDKROOT:-}" ]; then
            CLT=/Library/Developer/CommandLineTools
            case $(xcrun --find ld-classic 2>/dev/null) in
               "$CLT"/*) SDKROOT=$(DEVELOPER_DIR=$CLT xcrun --show-sdk-path) ;;
               *)        SDKROOT=$(xcrun --show-sdk-path) ;;
            esac
         fi
         export SDKROOT
         #  LLVM was built with Apple's clang and libc++ (build-llvm.sh), so
         #  GNAT's g++, which links the compiler, must not add libstdc++.
         HOST_LDFLAGS="-nostdlib++ -lc++"
         ;;
      *)
         HOST_TARGET=$(gcc -dumpmachine)
         HOST_LDFLAGS=
         ;;
   esac

   #  LDFLAGS replaces the Makefile's shared-LLVM default: link LLVM and
   #  clangBasic statically, libstdc++/libgcc too (see gnat_llvm.gpr).
   #  llvm-config prints one line per option; a newline inside LDFLAGS
   #  would end the recipe's gprbuild command, hence the tr.
   LLVM_CONFIG=$LLVM_PREFIX/bin/llvm-config
   PATH=$LLVM_PREFIX/bin:$PATH make -C "$LI" PROCS="$JOBS" \
     LLVM_CONFIG="$LLVM_CONFIG" CLANG_LINK_LIB=clangBasic \
     llvm_target="$HOST_TARGET" \
     LDFLAGS="$($LLVM_CONFIG --link-static --ldflags --libs all --system-libs \
                | tr '\n' ' ') $HOST_LDFLAGS" \
     "$@"
}

step_compiler () {
   #  gnatlib-automated = build-opt (Production compiler) + native runtime
   #  with copied (not symlinked) sources.
   llvm_make gnatlib-automated
   #  The default target triple is baked in from "clang -dumpmachine".
   if grep -q 'Triple : constant String := ""' "$LI/obj/options-target.ads"; then
      echo "error: empty default target triple" >&2
      exit 1
   fi
}

step_wasm () {
   : "${EMCC:?}" "${WASI_SYSROOT:?}"
   #  LLVM's ar for the runtime libraries: the one of macOS only knows the
   #  object files of macOS, and makes a library that wasm-ld finds nothing in.
   WASM_AR="$LLVM_PREFIX/bin/llvm-ar q"
   for enc in legacy exnref; do
      GNAT_WASM_EH=$enc llvm_make -o build -o setup \
        EMCC="$EMCC" \
        WASM_CC="$LLVM_PREFIX/bin/clang" \
        WASM_CC_SYSROOT="$(dirname "$(command -v "$EMCC")")/cache/sysroot" \
        WASI_CC="$LLVM_PREFIX/bin/clang" WASI_SYSROOT="$WASI_SYSROOT" \
        AR="$WASM_AR" LLVM_RANLIB="$LLVM_PREFIX/bin/llvm-ranlib" \
        wasm-eh wasm-emcc-eh wasm-wasi-eh
   done
   llvm_make -o build -o setup EMCC="$EMCC" \
     AR="$WASM_AR" LLVM_RANLIB="$LLVM_PREFIX/bin/llvm-ranlib" \
     wasm wasm-emcc
}

step_android () {
   : "${ANDROID_NDK:?}"
   #  No debug information, as in the native runtime: it triples the size
   for abi in ${ANDROID_ABIS:-arm64-v8a armeabi-v7a x86_64}; do
      llvm_make -o build -o setup ANDROID_ABI="$abi" ANDROID_CFLAGS=-O2 android
   done
}

for s in "$@"; do
   "step_$s"
done
