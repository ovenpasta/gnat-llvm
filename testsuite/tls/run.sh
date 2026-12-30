#!/bin/bash
#  A thread-local variable that a shared library defines, and one of another
#  Ada unit: neither may be accessed as if it were part of the unit that uses
#  it. That doesn't link in code that isn't position-independent.
#
#  Environment:
#    GNAT_LLVM     directory with llvm-gnatmake (default:
#                  ../../llvm-interface/bin)
#    CC            C compiler (default: gcc, as GNAT has it; on macOS clang,
#                  as GCC emulates thread-local variables there)
#
#  Exit status: 0 if every program passed

set -u
here=$(cd "$(dirname "$0")" && pwd)
bin=$(cd "${GNAT_LLVM:-$here/../../llvm-interface/bin}" && pwd) || exit 1
PATH=$bin:$PATH
out=$(mktemp -d) || exit 1
trap 'rm -rf "${out:?}"' EXIT
cd "$out" || exit 1

case $(uname -s) in
  Darwin) CC=${CC:-clang} ;;
  *)      CC=${CC:-gcc} ;;
esac
"$CC" -shared -fPIC -o libtls_shared.so "$here/tls_shared.c" || exit 1

failed=0
for mode in "-fno-pic -no-pie" "-fPIE -pie"; do
  read -r compile link <<< "$mode"
  if llvm-gnatmake -q -f "$here/tls_check.adb" "$compile" \
       -largs -L. -ltls_shared -Wl,-rpath,"$out" "$link" > log 2>&1 &&
     timeout 60 ./tls_check > log 2>&1 && grep -q ': PASS$' log
  then
    echo "PASS: tls_check $compile"
  else
    cat log
    echo "FAIL: tls_check $compile"
    failed=1
  fi
  rm -f tls_check
done
exit $failed
