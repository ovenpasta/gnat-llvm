#!/bin/bash
#  Build and run the tests of exceptions raised by a signal (README.md).
#
#  Usage: run.sh [native|android|gcc]
#
#  Environment:
#    SWITCHES      compile with these switches only, not with each of the sets
#                  below
#    GNAT_LLVM     directory with llvm-gnatmake, as an absolute path
#                  (default: ../../llvm-interface/bin)
#    OUT           build directory (default: a temporary one, deleted at the
#                  end)
#  For android:
#    ADB           adb command, with options if needed (default: adb), which
#                  may be the Windows adb.exe under WSL. The files on the
#                  device are deleted at the end. For x86_64 without ADB,
#                  static executables run on the host, an x86_64 Linux
#    ANDROID_ABI   arm64-v8a (default), armeabi-v7a or x86_64
#    ANDROID_API   API level (default: 29)
#    RTS           runtime, as an absolute path (default: the one "make
#                  android" makes)
#
#  Exit status: 0 if every test passed

set -u -o pipefail

here=$(cd "$(dirname "$0")" && pwd)
target=${1:-native}
bin=${GNAT_LLVM:-$here/../../llvm-interface/bin}
if [ -n "${OUT:-}" ]; then
  mkdir -p "$OUT" && out=$(cd "$OUT" && pwd) || exit 1
else
  out=$(mktemp -d) || exit 1
  trap 'rm -rf "$out"' EXIT
fi
trap 'exit 130' INT
trap 'exit 143' TERM HUP
failed=0 xpassed=0
#  The bash of macOS, 3.2, calls an empty array unbound: hence ${a[@]+...}
builder=(llvm-gnatmake) cargs=() largs=() args=() device=false

#  On x86, an invalid integer division must raise an exception
case $target,$(uname -m) in
  native,x86_64 | native,i?86 | gcc,x86_64 | gcc,i?86) args=(division-traps) ;;
esac

device_cleanup () {
  [ -n "${OUT:-}" ] || rm -rf "$out"
  local try
  for try in 1 2 3 4; do
    "${adb[@]}" shell rm -rf $device_dir < /dev/null && return
    sleep 2
  done
  echo "warning: could not delete $device_dir on the device" >&2
}

case $target in
  native) ;;
  gcc) builder=(gnatmake) ;;
  android)
    case ${ANDROID_ABI:-arm64-v8a} in
      arm64-v8a)   triple=aarch64-linux-android ;;
      armeabi-v7a) triple=armv7a-linux-androideabi ;;
      x86_64)      triple=x86_64-linux-android args=(division-traps) ;;
      *) echo "error: ANDROID_ABI=$ANDROID_ABI: use arm64-v8a, armeabi-v7a" \
              "or x86_64" >&2
         exit 1 ;;
    esac
    rts=${RTS:-$here/../../llvm-interface/lib/gnat-llvm/$triple/rts-android}
    strip=$bin/../libexec/gnat-llvm/$triple/bin/llvm-strip
    triple+=${ANDROID_API:-29}
    builder+=(--RTS="$rts")
    cargs=(--target=$triple)
    largs=(--target=$triple)
    if [ -z "${ADB:-}" ] &&
       [ "${ANDROID_ABI:-} $(uname -s -m)" = "x86_64 Linux x86_64" ]; then
      largs+=(-static)
    else
      device=true
      read -r -a adb <<< "${ADB:-adb}"
      device_dir=/data/local/tmp/gnat-llvm-signal
      free=$("${adb[@]}" shell df -k /data/local/tmp < /dev/null |
             awk 'END { print int($4 / 1024) }')
      if [ "$free" -lt 1536 ]; then
        echo "error: only $free MB free on the device, or no device" >&2
        exit 1
      fi
      trap device_cleanup EXIT
      "${adb[@]}" shell mkdir -p $device_dir < /dev/null || exit 1
    fi ;;
  *) echo "usage: run.sh [native|android|gcc]" >&2; exit 1 ;;
esac
[ $target = gcc ] || export PATH=$bin:$PATH

#  run EXE: run it on the target
run () {
  if $device; then
    local src=$out/stripped/$1
    mkdir -p "$out/stripped"
    "$strip" -o "$src" "$out/$1" || return 1
    case ${adb[0]} in *.exe) src=$(wslpath -w "$src") ;; esac
    "${adb[@]}" push "$src" $device_dir/ > /dev/null < /dev/null &&
      timeout 120 "${adb[@]}" shell \
        "cd $device_dir && chmod 755 $1 && ./$1 ${args[*]}" < /dev/null |
      tr -d '\r'
  else
    timeout 120 "$out/$1" ${args[@]+"${args[@]}"}
  fi
}

#  check SWITCHES...: build the tests with SWITCHES and run them
check () {
  local main log
  for main in sig_notask sig_task limit_same limit_inlined; do
    log=$out/$main.log
    rm -f "$out/$main" "$out"/*.o "$out"/*.ali
    if ! (cd "$out" && "${builder[@]}" -q -f "$@" "$here/$main.adb" -o $main \
            -cargs ${cargs[@]+"${cargs[@]}"} \
            -largs ${largs[@]+"${largs[@]}"}) > "$log" 2>&1; then
      cat "$log"
      echo "FAIL: $main $*: build"
      failed=1
      continue
    fi

    local status try
    for try in 1 2 3 4; do
      run $main > "$log" 2>&1
      status=$?
      #  WSL may fail to start adb.exe when the host is busy
      grep -q "UtilAcceptVsock" "$log" || break
      sleep 2
    done
    case $main in
      limit_*)
        if grep -q "^caught" "$log"; then
          echo "XPASS: $main $*"
          xpassed=$((xpassed + 1))
        elif grep -q "^raised STORAGE_ERROR" "$log"; then
          echo "XFAIL: $main $*"
        else
          cat "$log"
          echo "FAIL: $main $*: neither caught nor unhandled"
          failed=1
        fi ;;
      *)
        if [ $status = 0 ] && grep -q "^ok:" "$log" &&
           ! grep -q "^FAIL" "$log"; then
          echo "PASS: $main $* ($(grep -c "^ok:" "$log") checks)"
        else
          cat "$log"
          echo "FAIL: $main $* (exit status $status)"
          failed=1
        fi ;;
    esac
  done
}

echo "== $target (in $out)"
if [ -n "${SWITCHES:-}" ]; then
  read -r -a switches <<< "$SWITCHES"
  check "${switches[@]}"
else
  for level in -O0 -O1 -O2 -O3; do
    check $level
  done
  check -O2 -gnatn
  check -O2 -gnatp -fnon-call-exceptions
fi

summary="All passed"
[ $failed = 0 ] || summary="Some tests FAILED"
[ $xpassed = 0 ] || summary+=", $xpassed XPASS: known limitations that work"
echo "$summary"
exit $failed
