#!/bin/sh
#  Write the notices for what the shared runtime has of the Android NDK: NOTICE,
#  with the object files that the linker took, and the NDK's own notices with
#  their licences. "make android" runs this.
#
#  Usage: notice.sh NDK_BIN DIRECTORY MAP...
#    NDK_BIN    toolchains/llvm/prebuilt/<host>/bin of the NDK
#    DIRECTORY  where to write NOTICE and licenses/
#    MAP        the linker's map (-Wl,-Map) of each library, <library>.map

set -eu
prefix=$(cd "$1/.." && pwd -P)
dir=$2
shift 2
revision=$(sed -n 's/^Pkg.Revision *= *//p' "$prefix/../../../../source.properties")

mkdir -p "$dir/licenses"
cp "$prefix/NOTICE" "$dir/licenses/NDK-toolchain-NOTICE"
cp "$prefix/sysroot/NOTICE" "$dir/licenses/NDK-sysroot-NOTICE"
{
   cat << EOF
The shared libraries of this runtime contain object files of the Android NDK
$revision (https://developer.android.com/ndk), which clang links into any
shared library:

- lib/clang/*/lib/linux/*/libunwind.a: LLVM's libunwind, and
  lib/clang/*/lib/linux/libclang_rt.builtins-*.a: LLVM's compiler-rt, both under
  the Apache License 2.0 with LLVM Exceptions, and the older licences of LLVM.
  Their texts are in licenses/NDK-toolchain-NOTICE.
- crtbegin_so.o and crtend_so.o of sysroot/usr/lib: bionic, of the Android Open
  Source Project, under BSD licences. Their texts are in
  licenses/NDK-sysroot-NOTICE.

Both files are copies of the NDK's, and also have notices for parts of it that
aren't here. The static libraries of this runtime have nothing of the NDK, but
programs linked with the NDK do.
EOF
   for map; do
      #  A line of the map for an input section ends in FILE:(SECTION), FILE
      #  being ARCHIVE(MEMBER) for libraries
      list=$(sed -n "s|^.* \($prefix/[^:]*\):(.*|\1|p" "$map" |
             sed -e "s|^$prefix/||" -e 's|^bin/\.\./||' | sort -u)
      [ -n "$list" ] || { echo "notice.sh: no NDK files in $map" >&2; exit 1; }
      echo
      echo "$(basename "$map" .map):"
      echo "$list" | sed 's/^/  /'
   done
} > "$dir/NOTICE"
