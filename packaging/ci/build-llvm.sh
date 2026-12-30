#!/bin/sh
#  Build a static LLVM + clang + lld for linking GNAT-LLVM into
#  self-contained binaries, and for bundling clang / wasm-ld with it.
#
#  Usage: build-llvm.sh PREFIX
#
#  Environment:
#    LLVM_VERSION  release to build (default 21.1.8)
#    CC, CXX       host compilers. On Linux, use GNAT's gcc/g++ so LLVM and
#                  the GNAT-LLVM C++ parts share one libstdc++. On macOS the
#                  default is Apple's clang, with the system's libc++
#    MACOSX_DEPLOYMENT_TARGET  oldest macOS the binaries run on (default 12.0)
#    JOBS          parallel jobs (default: nproc)
#    TARGETS       LLVM backends (default: both hosts, WebAssembly and the
#                  embedded targets below)

set -eu

PREFIX=$1
LLVM_VERSION=${LLVM_VERSION:-21.1.8}
JOBS=${JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu)}
WORK=${WORK:-$PWD/llvm-work}

case $(uname -m) in
   x86_64)        HOST_TARGET=X86 ;;
   aarch64|arm64) HOST_TARGET=AArch64 ;;
   *)             echo "unsupported host: $(uname -m)" >&2; exit 1 ;;
esac

#  On Linux, libstdc++ and libgcc are linked statically, so that the binaries
#  only need libc.  macOS has no static C++ library, and every Mac has
#  libc++.
case $(uname -s) in
   Darwin)
      CC=${CC:-/usr/bin/clang}
      CXX=${CXX:-/usr/bin/clang++}
      STATIC_CXX=OFF
      export MACOSX_DEPLOYMENT_TARGET=${MACOSX_DEPLOYMENT_TARGET:-12.0}
      ;;
   *)
      CC=${CC:-gcc}
      CXX=${CXX:-g++}
      STATIC_CXX=ON
      ;;
esac

#  Every toolchain has the same backends, whatever its host: either host,
#  WebAssembly, and embedded ARM (Cortex-M and -A), RISC-V, AVR and MSP430.
#  Xtensa is left out: LLVM 21's experimental backend cannot yet compile
#  Ada with run-time checks.
TARGETS=${TARGETS:-X86;AArch64;ARM;RISCV;AVR;MSP430;WebAssembly}
case ";$TARGETS;" in
   *";$HOST_TARGET;"*) ;;
   *) echo "TARGETS must include the host's $HOST_TARGET" >&2; exit 1 ;;
esac

mkdir -p "$WORK"
cd "$WORK"

if [ ! -d llvm-project ]; then
   git clone --depth 1 --branch "llvmorg-$LLVM_VERSION" \
     https://github.com/llvm/llvm-project.git
fi

#  Static libraries only (BUILD_SHARED_LIBS / LLVM_BUILD_LLVM_DYLIB off),
#  and no optional host libraries, so the resulting binaries only need
#  libc (and libc++ on macOS).
cmake -G Ninja -S llvm-project/llvm -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DCMAKE_C_COMPILER="$CC" \
  -DCMAKE_CXX_COMPILER="$CXX" \
  -DLLVM_ENABLE_PROJECTS="clang;lld" \
  -DLLVM_TARGETS_TO_BUILD="$TARGETS" \
  -DLLVM_ENABLE_ASSERTIONS=OFF \
  -DLLVM_ENABLE_ZLIB=OFF \
  -DLLVM_ENABLE_ZSTD=OFF \
  -DLLVM_ENABLE_LIBXML2=OFF \
  -DLLVM_ENABLE_LIBEDIT=OFF \
  -DLLVM_ENABLE_TERMINFO=OFF \
  -DLLVM_ENABLE_LIBPFM=OFF \
  -DLLVM_STATIC_LINK_CXX_STDLIB="$STATIC_CXX" \
  -DLLVM_INCLUDE_TESTS=OFF \
  -DLLVM_INCLUDE_EXAMPLES=OFF \
  -DLLVM_INCLUDE_BENCHMARKS=OFF \
  -DLLVM_INCLUDE_DOCS=OFF \
  -DCLANG_ENABLE_ARCMT=OFF \
  -DCLANG_ENABLE_STATIC_ANALYZER=OFF \
  -DCLANG_PLUGIN_SUPPORT=OFF \
  -DLLVM_PARALLEL_LINK_JOBS=2

ninja -C build -j "$JOBS" install
