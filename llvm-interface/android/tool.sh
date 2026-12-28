#!/bin/sh
#  Runs the tool that it is called as, from the user's Android NDK or gprbuild.
#  "make android" installs it in libexec/gnat-llvm/android, with links to it in
#  libexec/gnat-llvm/<target>/bin for the tools that llvm-gcc (llvm-helper, the
#  NDK's clang) and android.cgpr use, so that no file has the path of the NDK
#  and GNAT-LLVM can be moved.
#
#  Environment: ANDROID_NDK, the NDK's directory (default: ANDROID_NDK_ROOT,
#  ANDROID_NDK_HOME, or $HOME/android/ndk).

tool=${0##*/}
case $tool in
   gprbind | gprlib)
      gprbuild=$(command -v gprbuild) || {
         echo "$tool: no gprbuild on the PATH" >&2
         exit 1
      }
      exec "$(dirname "$(readlink -f "$gprbuild")")/../libexec/gprbuild/$tool" \
         "$@" ;;
   llvm-helper) tool=clang ;;
esac

ndk=${ANDROID_NDK:-${ANDROID_NDK_ROOT:-${ANDROID_NDK_HOME:-$HOME/android/ndk}}}
for bin in "$ndk"/toolchains/llvm/prebuilt/*/bin; do
   [ -x "$bin/$tool" ] && exec "$bin/$tool" "$@"
done
echo "$0: no Android NDK in $ndk: set ANDROID_NDK to its directory" >&2
exit 1
