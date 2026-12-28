#!/bin/bash
#  Tasks of a thread that Ada didn't create: the runtime must have a block or
#  subprogram that the thread executes wait for its tasks, as in an Ada task.
#  Needs patches/gcc-16-foreign-thread-tasks.patch in the runtime.
#
#  Usage: run.sh [native|gcc]     (gcc: with the gnatmake on the PATH, which
#                                  fails without the patch)
#
#  Environment:
#    GNAT_LLVM     directory with llvm-gnatmake (default:
#                  ../../llvm-interface/bin)
#    CC            C compiler (default: gcc, as GNAT has it)
#
#  Exit status: 0 if every test passed

set -u
here=$(cd "$(dirname "$0")" && pwd)
bin=${GNAT_LLVM:-$here/../../llvm-interface/bin}
case ${1:-native} in
  native) gnatmake=$(cd "$bin" && pwd)/llvm-gnatmake; PATH=$bin:$PATH ;;
  gcc)    gnatmake=gnatmake ;;
  *)      echo "usage: run.sh [native|gcc]" >&2; exit 1 ;;
esac
out=$(mktemp -d) || exit 1
trap 'rm -rf "${out:?}"' EXIT
cd "$out" || exit 1

"${CC:-gcc}" -c -O2 -pthread "$here/start.c" &&
  "$gnatmake" -q -O2 -gnatwa -I"$here" foreign_check.adb -largs start.o ||
  { echo "FAIL: build"; exit 1; }

failed=0
for name in wait nested terminate terminate2 allocate abort activation; do
  if timeout 20 ./foreign_check $name > log 2>&1; then
    echo "PASS: $name"
  else
    echo "FAIL: $name (exit status $?)"
    cat log
    failed=1
  fi
done
exit $failed
