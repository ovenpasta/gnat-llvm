#!/bin/bash
#  Compiler bugs that were fixed: build each program here at -O0 and -O2, and
#  run it. Each one checks its own results, and prints "...: PASS" at the end.
#
#  Environment:
#    GNAT_LLVM     directory with llvm-gnatmake (default:
#                  ../../llvm-interface/bin)
#
#  Exit status: 0 if every program passed

set -u
here=$(cd "$(dirname "$0")" && pwd)
bin=$(cd "${GNAT_LLVM:-$here/../../llvm-interface/bin}" && pwd) || exit 1
PATH=$bin:$PATH
out=$(mktemp -d) || exit 1
trap 'rm -rf "${out:?}"' EXIT
cd "$out" || exit 1

failed=0
for file in "$here"/*.adb; do
  main=$(basename "$file" .adb)
  for opt in -O0 -O2; do
    if llvm-gnatmake -q -f -gnat2022 $opt "$file" > log 2>&1 &&
       timeout 60 "./$main" > log 2>&1 && tail -1 log | grep -q ': PASS$'
    then
      echo "PASS: $main $opt"
    else
      cat log
      echo "FAIL: $main $opt"
      failed=1
    fi
  done
done
exit $failed
