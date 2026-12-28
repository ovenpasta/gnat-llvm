#!/bin/bash
#  Run every Android test but ACATS (ANDROID.md): smoke/, rts/, checks/ and
#  testsuite/signal-exceptions. Each has its own options, in environment
#  variables; ADB is the one that all need, to use a device:
#
#    ADB="adb -s SERIAL" ./run.sh
#
#  Exit status: 0 if all of them passed, on the device too.

here=$(cd "$(dirname "$0")" && pwd)
[ -n "${ADB:-}" ] || { echo "error: set ADB, see ANDROID.md" >&2; exit 1; }

failed=()
run () {
  echo "=== $*"
  "$@" || failed+=("$(basename "$(dirname "$1")")")
}

run "$here/smoke/run.sh" aarch64 armv7a
run "$here/rts/run.sh"
run "$here/checks/run.sh"
run "$here/../../testsuite/signal-exceptions/run.sh" android

if [ ${#failed[@]} != 0 ]; then
  echo "=== FAILED: ${failed[*]}"
  exit 1
fi
echo "=== All passed"
