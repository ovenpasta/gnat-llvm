#!/bin/bash
#  Run every Android test but ACATS (ANDROID.md): smoke/, rts/, checks/ and
#  testsuite/signal-exceptions. Each has its own options, in environment
#  variables; ADB is the one that all need, to use a device:
#
#    ADB="adb -s SERIAL" ./run.sh
#
#  ANDROID_ABI chooses the ABI: arm64-v8a (default), armeabi-v7a or x86_64. The
#  last one doesn't need a device: static executables run on an x86_64 Linux
#  host.
#
#  Exit status: 0 if all of them passed, on the device too.

here=$(cd "$(dirname "$0")" && pwd)
case ${ANDROID_ABI:-arm64-v8a} in
  arm64-v8a)   archs=(aarch64 armv7a) ;;
  armeabi-v7a) archs=(armv7a) ;;
  x86_64)      archs=(x86_64) ;;
  *) echo "error: ANDROID_ABI=$ANDROID_ABI: use arm64-v8a, armeabi-v7a or" \
          "x86_64" >&2
     exit 1 ;;
esac
[ -n "${ADB:-}" ] || [ "${ANDROID_ABI:-}" = x86_64 ] ||
  { echo "error: set ADB, see ANDROID.md" >&2; exit 1; }

failed=()
run () {
  echo "=== $*"
  "$@" || failed+=("$(basename "$(dirname "$1")")")
}

run "$here/smoke/run.sh" "${archs[@]}"
run "$here/rts/run.sh"
run "$here/checks/run.sh"
run "$here/../../testsuite/signal-exceptions/run.sh" android

if [ ${#failed[@]} != 0 ]; then
  echo "=== FAILED: ${failed[*]}"
  exit 1
fi
echo "=== All passed"
