#!/bin/bash
#  Compiler bugs that were fixed: build each program here at -O0 and -O2, and
#  run it. Each one checks its own results, and prints "...: PASS" at the end.
#
#  Lines at the start of a program may have more to say:
#    --  Switches: ...     more switches to compile it with
#    --  Compiler: ...     text that the compiler's output must contain
#    --  Not compiler: ... text that it must not contain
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

check_output () {  # check_output FILE: the compiler's output, in log
  local text ok=0
  while IFS= read -r text; do
    grep -qF -e "$text" log || { echo "missing: $text"; ok=1; }
  done < <(sed -n 's/^--  Compiler: //p' "$1")
  while IFS= read -r text; do
    ! grep -F -e "$text" log || ok=1
  done < <(sed -n 's/^--  Not compiler: //p' "$1")
  return $ok
}

#  The bash of macOS, 3.2, calls an empty array unbound: hence ${a[@]+...}
failed=0
for file in "$here"/*.adb; do
  main=$(basename "$file" .adb)
  read -ra switches <<< "$(sed -n 's/^--  Switches: //p' "$file")"
  for opt in -O0 -O2; do
    if llvm-gnatmake -q -f -gnat2022 $opt \
         ${switches[@]+"${switches[@]}"} "$file" > log 2>&1 &&
       check_output "$file" &&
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
