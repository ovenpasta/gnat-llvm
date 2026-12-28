#!/bin/bash
#  Android smoke test (ANDROID.md, Phase 1): compile the Ada unit Smoke
#  with llvm-gcc for an Android triple, link it with a C main using the NDK
#  clang (PIE and -static), check the ELF headers, and run it:
#
#  - the static executable on the host: under qemu-aarch64 or qemu-arm for
#    the Arm ABIs, directly for x86_64 and i686 on an x86_64 Linux host
#    (32-bit bionic aborts when the host's pid_max is above 65535, so the
#    32-bit host runs are skipped then),
#  - both executables on a device or emulator, if ADB is set, for the ABIs
#    it supports (ro.product.cpu.abilist).
#
#  Usage: run.sh [aarch64|x86_64|armv7a|i686 ...]       (default: aarch64)
#
#  Environment:
#    ANDROID_NDK   NDK root (default: $HOME/android/ndk)
#    ANDROID_API   API level (default: 29)
#    GNAT_LLVM     directory with llvm-gcc (default: ../../bin)
#    QEMU_DIR      directory with qemu-aarch64 and qemu-arm (default: PATH,
#                  else $HOME/android/qemu/usr/bin)
#    ADB           adb command, with options if needed, e.g. "adb -s SERIAL".
#                  From WSL with the device on Windows, use the Windows
#                  adb.exe: the files are then staged in a Windows directory
#                  (ADB_STAGE, default %TEMP%\gnat-llvm-smoke) and pushed
#                  from there. The files on the device are deleted at the
#                  end.
#    OUT           build directory (default: a new temporary directory)
#
#  Exit status: 0 if every run passed, 1 if any check or run failed, 2 if
#  nothing could be run.

set -u -o pipefail

abspath () {
  case $1 in
    /*) echo "$1" ;;
    *) echo "$PWD/$1" ;;
  esac
}

here=$(cd "$(dirname "$0")" && pwd)
ndk=$(abspath "${ANDROID_NDK:-$HOME/android/ndk}")
api=${ANDROID_API:-29}
gnat_llvm=$(abspath "${GNAT_LLVM:-$here/../../bin}")
out=$(abspath "${OUT:-$(mktemp -d)}")
qemu_dir=${QEMU_DIR:+$(abspath "$QEMU_DIR")}
adb=${ADB:-}
device_dir=/data/local/tmp/gnat-llvm-smoke

host_tag=$(uname -s | tr '[:upper:]' '[:lower:]')-x86_64
ndkbin=$ndk/toolchains/llvm/prebuilt/$host_tag/bin
if [ ! -d "$ndkbin" ]; then
  for d in "$ndk"/toolchains/llvm/prebuilt/*/bin; do ndkbin=$d; done
fi
readelf=$ndkbin/llvm-readelf

passed=0 failed=0 skipped=0
pass () { echo "PASS: $*"; passed=$((passed + 1)); }
fail () { echo "FAIL: $*"; failed=$((failed + 1)); }
skip () { echo "SKIPPED: $*"; skipped=$((skipped + 1)); }
die () { echo "error: $*" >&2; exit 1; }

[ -x "$ndkbin/clang" ] || die "no NDK clang in $ndkbin (set ANDROID_NDK)"
[ -x "$gnat_llvm/llvm-gcc" ] ||
  die "no llvm-gcc in $gnat_llvm (set GNAT_LLVM)"

#  Run "$@" (an executable and its arguments), save its output in $log and
#  check the exit status and the final verdict line.
run_check () {
  local what=$1 log=$2
  shift 2
  local try status
  for try in 1 2 3 4; do
    "$@" 2>&1 | tr -d '\r' > "$log"
    status=$?
    #  WSL may fail to start adb.exe when the host is busy
    grep -q "UtilAcceptVsock" "$log" || break
    sleep 2
  done
  cat "$log"
  if [ $status = 0 ] && grep -q "^android smoke: PASS" "$log"; then
    pass "$what"
  else
    fail "$what"
  fi
}

qemu_for () {
  local q=qemu-$1
  if [ -n "$qemu_dir" ]; then echo "$qemu_dir/$q"
  elif command -v "$q" > /dev/null; then command -v "$q"
  else echo "$HOME/android/qemu/usr/bin/$q"
  fi
}

#  Delete what the runs left on the device, and the staging directory if it
#  is empty: ADB_STAGE may have files of the user
device_cleanup () {
  local try
  [ -n "$stage" ] && rmdir "$stage" 2> /dev/null
  for try in 1 2 3 4; do
    timeout 30 "${adb_cmd[@]}" shell rm -rf $device_dir < /dev/null && return
    sleep 2
  done
  echo "warning: could not delete $device_dir on the device" >&2
}

#  Device setup: the ABIs it supports, and for a Windows adb.exe, a staging
#  directory it can read.
device_abis= stage=
if [ -n "$adb" ]; then
  set -f
  adb_cmd=($adb)
  set +f
  if ! device_abis=$("${adb_cmd[@]}" shell getprop ro.product.cpu.abilist |
                     tr -d '\r'); then
    die "$adb: cannot reach a device"
  fi
  echo "device ABIs: $device_abis"
  case ${adb_cmd[0]} in
    *.exe)
      if [ -n "${ADB_STAGE:-}" ]; then
        stage=$ADB_STAGE
      else
        cmd=$(command -v cmd.exe || echo /mnt/c/Windows/System32/cmd.exe)
        win_temp=$(cd /mnt/c && "$cmd" /c echo %TEMP% 2> /dev/null |
                   tr -d '\r')
        stage=$(wslpath -u "$win_temp" 2> /dev/null || true)/gnat-llvm-smoke
        [ "$stage" = /gnat-llvm-smoke ] && stage=/mnt/c/Android/tmp-smoke
      fi
      mkdir -p "$stage" || die "cannot create staging directory $stage" ;;
  esac
fi

#  Push $1 to the device and print the path to run it with.
push () {
  local src=$1
  if [ -n "$stage" ]; then
    cp "$src" "$stage/" && src=$(wslpath -w "$stage/$(basename "$1")")
  fi
  local try status
  for try in 1 2 3 4; do
    "${adb_cmd[@]}" push "$src" $device_dir/ > /dev/null
    status=$?
    [ $status = 0 ] && break
    sleep 2
  done
  [ -z "$stage" ] || rm -f "$stage/$(basename "$1")"
  return $status
}

if [ -n "$adb" ]; then
  free=$("${adb_cmd[@]}" shell df -k /data/local/tmp |
           awk 'END { print int($4 / 1024) }')
  [ "$free" -ge 1536 ] ||
    die "only $free MB free on the device, and this needs 1536 MB"
  trap device_cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM HUP
  "${adb_cmd[@]}" shell mkdir -p $device_dir
fi

for arch in "${@:-aarch64}"; do
  case $arch in
    aarch64) triple=aarch64-linux-android$api abi=arm64-v8a
             ptr=8 page=0x4000 qemu=$(qemu_for aarch64) ;;
    x86_64)  triple=x86_64-linux-android$api abi=x86_64
             ptr=8 page=0x4000 qemu= ;;
    armv7a)  triple=armv7a-linux-androideabi$api abi=armeabi-v7a
             ptr=4 page=0x1000 qemu=$(qemu_for arm) ;;
    i686)    triple=i686-linux-android$api abi=x86
             ptr=4 page=0x1000 qemu= ;;
    *) fail "$arch: unsupported architecture" \
            "(supported: aarch64, x86_64, armv7a, i686)"
       continue ;;
  esac

  dir=$out/$triple
  mkdir -p "$dir"
  cp "$here/smoke.ads" "$here/smoke.adb" "$here/main.c" "$dir"
  cd "$dir" || die "cannot enter $dir"
  echo "== $triple (in $dir)"

  if ! "$gnat_llvm/llvm-gcc" -c -O2 -gnatp --target="$triple" smoke.adb ||
     ! "$ndkbin/$triple-clang" -O2 main.c smoke.o -o smoke_pie ||
     ! "$ndkbin/$triple-clang" -O2 -static main.c smoke.o -o smoke_static
  then
    fail "$triple: build"
    continue
  fi

  elf_ok=true
  for exe in smoke_pie smoke_static; do
    "$readelf" -lW $exe > $exe.phdrs
    grep -E "^ +(LOAD|TLS) " $exe.phdrs
    #  LOAD segments aligned to the largest page size of the ABI: 16 KB
    #  for the 64-bit ones (NDK r28+ default), 4 KB for the 32-bit ones
    for a in $(awk '$1 == "LOAD" { print $NF }' $exe.phdrs); do
      if [ $((a)) -lt $((page)) ] || [ $((a % page)) -ne 0 ]; then
        echo "$exe: LOAD alignment $a, not a multiple of $page"
        elf_ok=false
      fi
    done
    #  On Arm, bionic needs the executable's PT_TLS aligned to at least
    #  8 words, since it reserves TLS slots after the thread pointer
    tls=$(awk '$1 == "TLS" { print $NF }' $exe.phdrs)
    case $arch in
      aarch64 | armv7a)
        if [ -n "$tls" ] && [ $((tls)) -lt $((8 * ptr)) ]; then
          echo "$exe: PT_TLS alignment $tls below $((8 * ptr))"
          elf_ok=false
        fi ;;
    esac
  done
  "$readelf" -dW smoke_pie | grep -E "NEEDED|FLAGS"
  if $elf_ok; then pass "$triple: ELF headers"
  else fail "$triple: ELF headers"; fi

  #  Host run of the static executable
  pid_max=$(cat /proc/sys/kernel/pid_max 2> /dev/null || echo 0)
  if [ $ptr = 4 ] && [ "$pid_max" -gt 65535 ]; then
    skip "$triple static on host (32-bit bionic needs pid_max <= 65535," \
         "here $pid_max)"
  elif [ -n "$qemu" ]; then
    if [ -x "$qemu" ]; then
      run_check "$triple static under $(basename "$qemu")" host.out \
                "$qemu" ./smoke_static
    else
      skip "$triple static on host (no $(basename "$qemu"))"
    fi
  elif [ "$(uname -s -m)" = "Linux x86_64" ]; then
    run_check "$triple static on host" host.out ./smoke_static
  else
    skip "$triple static on host (not an x86_64 Linux host)"
  fi

  #  Device runs
  if [ -n "$adb" ]; then
    case ,$device_abis, in
      *,$abi,*)
        for exe in smoke_pie smoke_static; do
          name=smoke_${triple}_${exe#smoke_}
          "$ndkbin/llvm-strip" -o "$name" $exe
          if push "$dir/$name"; then
            run_check "$triple $exe on device" $exe.device.out \
                      "${adb_cmd[@]}" shell \
                      "cd $device_dir && chmod 755 $name && ./$name"
          else
            fail "$triple $exe: adb push"
          fi
        done ;;
      *) skip "$triple on device (device ABIs: $device_abis)" ;;
    esac
  fi
done

echo "android smoke: $passed passed, $failed failed, $skipped skipped" \
     "(output in $out)"
if [ $failed -gt 0 ]; then
  exit 1
elif [ $passed -eq 0 ] ||
     ! grep -qs "^android smoke: PASS" "$out"/*/host.out \
                                       "$out"/*/*.device.out; then
  echo "android smoke: NOTHING RAN (no executable was run)"
  exit 2
fi
