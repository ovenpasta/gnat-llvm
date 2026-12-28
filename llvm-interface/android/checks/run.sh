#!/bin/bash
#  Android runtime checks (ANDROID.md, Phase 3): build the programs of this
#  directory for Android and natively, run them on both, and compare. On the
#  device, a program must exit with the same status and print the same as the
#  native one, but for the lines that start with "info:"; and all of them but
#  final_check check their own results too.
#
#  Usage: run.sh [PROGRAM ...]                 (default: all of them)
#
#  Environment:
#    ADB           adb command, with options if needed, e.g. "adb -s SERIAL",
#                  which may be the Windows adb.exe under WSL. Without it, only
#                  the native programs are run
#    ANDROID_ABI   arm64-v8a (default) or armeabi-v7a
#    ANDROID_API   API level to compile and link for (default: 29)
#    ADAFLAGS      compiler switches (default: -O2)
#    RTS           runtime root (default: the one "make android" makes)
#    GNAT_LLVM     directory with llvm-gnatmake (default: ../../bin)
#    OUT           build directory (default: a new temporary directory)
#
#  Exit status: 0 if every check passed on the device, 1 if any failed (or the
#  device can't be reached), 2 if nothing failed but the device wasn't used.

set -u -o pipefail

abspath () {
  case $1 in
    /*) echo "$1" ;;
    *) echo "$PWD/$1" ;;
  esac
}

here=$(cd "$(dirname "$0")" && pwd)
case ${ANDROID_ABI:-arm64-v8a} in
  arm64-v8a)   triple=aarch64-linux-android ;;
  armeabi-v7a) triple=armv7a-linux-androideabi ;;
  *) echo "error: ANDROID_ABI=$ANDROID_ABI: use arm64-v8a or armeabi-v7a" >&2
     exit 1 ;;
esac
gnat_llvm=$(abspath "${GNAT_LLVM:-$here/../../bin}")
rts=$(abspath "${RTS:-$here/../../lib/gnat-llvm/$triple/rts-android}")
helper=$gnat_llvm/../libexec/gnat-llvm/$triple/bin/llvm-helper
strip=$(dirname "$(readlink -f "$helper")")/llvm-strip
triple+=${ANDROID_API:-29}
out=$(abspath "${OUT:-$(mktemp -d)}")
device_dir=/data/local/tmp/gnat-llvm-checks
min_free=1536                                   # MB
read -r -a adb <<< "${ADB:-}"

passed=0 failed=0
pass () { echo "PASS: $*"; passed=$((passed + 1)); }
fail () { echo "FAIL: $*"; failed=$((failed + 1)); }
die () { echo "error: $*" >&2; exit 1; }

[ -x "$gnat_llvm/llvm-gnatmake" ] ||
  die "no llvm-gnatmake in $gnat_llvm (set GNAT_LLVM)"
export PATH=$gnat_llvm:$PATH
export LC_ALL=C.UTF-8

#  on_device COMMAND: run COMMAND, one string, on the device, and return its
#  exit status. adb may fail when the host is busy (under WSL), so the status
#  comes back in the output, and without it, try again.
on_device () {
  local text try
  for try in 1 2 3 4; do
    text=$(timeout 180 "${adb[@]}" shell "($1) 2>&1; echo \"[exit \$?]\"" \
             < /dev/null 2>&1 | tr -d '\r')
    if [[ $text =~ (.*)\[exit\ ([0-9]+)\]$ ]]; then
      printf %s "${BASH_REMATCH[1]}"
      return "${BASH_REMATCH[2]}"
    fi
    sleep 2
  done
  echo "error: no answer from the device ($ADB): $text"
  return 255
}

push () {
  local src=$1 try
  case ${adb[0]} in *.exe) src=$(wslpath -w "$1") ;; esac
  for try in 1 2 3 4; do
    timeout 120 "${adb[@]}" push "$src" $device_dir/ > /dev/null 2>&1 \
      < /dev/null && return
    sleep 2
  done
  return 1
}

cleanup () {
  trap - EXIT
  on_device "rm -rf $device_dir" > /dev/null ||
    echo "warning: could not delete $device_dir on the device" >&2
}

#  build PROGRAM: for both targets, each in its directory of $out
build () {
  local main=$1 flags=()
  read -r -a flags <<< "${ADAFLAGS--O2}"
  flags+=(-gnat2022 -I"$here")
  case $main in
    number_check)  flags+=(-gnatW8) ;;
    tasking_check) flags+=(-fstack-check) ;;
  esac
  (cd "$out/native" && llvm-gnatmake -q -f "${flags[@]}" $main.adb) \
    > "$out/$main.build.log" 2>&1 &&
  { [ ${#adb[@]} = 0 ] ||
    (cd "$out/android" &&
     llvm-gnatmake -q -f "${flags[@]}" --RTS="$rts" $main.adb \
       -cargs --target=$triple -largs --target=$triple &&
     "$strip" -o stripped/$main $main) >> "$out/$main.build.log" 2>&1; } ||
  { cat "$out/$main.build.log"; return 1; }
}

#  run PROGRAM TZ ARGUMENTS: ARGUMENTS as in a shell command
run () {
  local main=$1 tz=$2 args=$3 what="$1${2:+, TZ=$2}${3:+, $3}" native device
  local log=$out/$main.$((++runs))
  (cd "$out/native" && eval "TZ=$tz timeout 180 ./$main $args") \
    < /dev/null > "$log.native" 2>&1
  native=$?
  if [ $main != final_check ] && [ $native != 0 ]; then
    cat "$log.native"
    fail "$what, native (exit status $native)"
  fi
  [ ${#adb[@]} = 0 ] && return

  on_device "cd $device_dir && TZ=$tz TMPDIR=$device_dir ./$main $args \
             < /dev/null" > "$log.device"
  device=$?
  grep "^info:" "$log.device"
  if diff <(grep -v "^info:" "$log.native") \
          <(grep -v "^info:" "$log.device") > "$log.diff" &&
     [ $native = $device ]
  then
    pass "$what ($(grep -vc "^info:" "$log.device") lines," \
         "exit status $device)"
  else
    grep "^FAIL" "$log.device"
    echo "native (<) and device (>):"
    cat "$log.diff"
    fail "$what (exit status $device, native $native)"
  fi
}

mkdir -p "$out/native" "$out/android/stripped" || exit 1
echo "== $triple, runtime $rts (in $out)"

if [ ${#adb[@]} != 0 ]; then
  [ -f "$rts/adalib/libgnarl.a" ] || die "no Android runtime in $rts"
  [ -x "$strip" ] || die "no $strip"
  free=$(on_device "df -k /data/local/tmp") || die "$free"
  free=$(awk 'END { print int($4 / 1024) }' <<< "$free")
  [ "$free" -ge $min_free ] ||
    die "only $free MB free on the device, and this needs $min_free MB"
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  on_device "rm -rf $device_dir; mkdir -p $device_dir" || exit 1
fi

runs=0
[ $# != 0 ] ||
  set -- os_check time_check socket_check tasking_check final_check \
         number_check int128_check
for main; do
  if [ $main = int128_check ] && [ "${ANDROID_ABI:-}" = armeabi-v7a ]; then
    echo "SKIPPED: $main (32-bit targets have no 128-bit types)"
    continue
  fi
  [ -f "$here/$main.adb" ] || die "no program $main"
  if ! build $main; then
    fail "$main: build"
    continue
  fi

  if [ ${#adb[@]} != 0 ] && ! push "$out/android/stripped/$main"; then
    fail "$main: adb push"
    continue
  fi
  [ ${#adb[@]} = 0 ] || on_device "chmod 755 $device_dir/$main"

  case $main in
    os_check)
      run $main UTC "one 'two words' ''" ;;
    time_check)
      for tz in UTC Asia/Kolkata America/New_York Australia/Lord_Howe; do
        run $main $tz ""
      done
      #  With the device's own time zone, which the host may not share
      if [ ${#adb[@]} != 0 ]; then
        if on_device "cd $device_dir && ./$main < /dev/null" \
             > "$out/$main.own.device"
        then
          pass "$main, time zone of the device"
        else
          cat "$out/$main.own.device"
          fail "$main, time zone of the device"
        fi
      fi ;;
    final_check)
      run $main "" ""
      run $main "" exception
      run $main "" exit ;;
    *)
      run $main "" "" ;;
  esac
done

echo "android checks: $passed passed, $failed failed (output in $out)"
[ $failed = 0 ] || exit 1
if [ ${#adb[@]} = 0 ]; then
  echo "android checks: NOTHING RAN on a device (ADB is not set)"
  exit 2
fi
