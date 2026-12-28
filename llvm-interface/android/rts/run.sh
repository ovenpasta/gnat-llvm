#!/bin/bash
#  Android runtime test (ANDROID.md): build hello.adb,
#  rts_check.adb and segv_notask.adb against the full runtime made by
#  "make android", with llvm-gnatmake as PIE and static executables,
#  rts_check also with the shared runtime (libgnat-NN.so), and hello with
#  gprbuild as a PIE, and run them:
#
#  - the static executables on the host, under qemu-aarch64 or qemu-arm
#    (32-bit bionic aborts when the host's pid_max is above 65535, so the
#    armeabi-v7a host runs are skipped then), or directly for x86_64 on an
#    x86_64 Linux host,
#  - every executable on a device or emulator, if ADB is set.
#
#  rts_check runs its checks (exceptions, a null dereference turned into
#  Storage_Error, tasks, a protected object, delay, Ada.Calendar), and is
#  run twice more to end with an unhandled exception, once raised and once
#  from SIGSEGV: these must exit with status 1 and the last-chance
#  handler's "raised ..." message. rts_check has tasks, so its signals go
#  to the tasking runtime's handler (s-intman); segv_notask, without tasks,
#  checks init.c's (on its alternate signal stack): a null dereference
#  caught in the caller, then "done". Under qemu-aarch64, an exception
#  raised from SIGSEGV loops in the signal handler, so the qemu runs leave
#  out the null dereferences, and segv_notask runs on the device only.
#
#  Usage: run.sh
#
#  Environment:
#    ANDROID_NDK   NDK root (default: $HOME/android/ndk)
#    ANDROID_API   API level to compile and link for (default: 29)
#    ANDROID_ABI   arm64-v8a (default), armeabi-v7a or x86_64
#    ADAFLAGS      compiler switches for the llvm-gnatmake builds
#                  (default: -O2)
#    RTS           runtime root (default: the one "make android" makes)
#    GNAT_LLVM     directory with llvm-gcc (default: ../../bin)
#    QEMU_DIR      directory with qemu-aarch64 and qemu-arm (default: PATH, else
#                  $HOME/android/qemu/usr/bin)
#    ADB           adb command, with options if needed, e.g. "adb -s SERIAL".
#                  From WSL with the device on Windows, use the Windows
#                  adb.exe: the files are then staged in a Windows directory
#                  (ADB_STAGE, default %TEMP%\gnat-llvm-rts) and pushed from
#                  there. If no device answers, that is a FAIL. The files
#                  on the device are deleted at the end.
#    OUT           build directory (default: a new temporary directory)
#
#  Exit status: 0 if every run passed, 1 if any build or run failed (or
#  the device can't be reached), 2 if nothing could be run.

set -u -o pipefail

abspath () {
  case $1 in
    /*) echo "$1" ;;
    *) echo "$PWD/$1" ;;
  esac
}

here=$(cd "$(dirname "$0")" && pwd)
ndk=$(abspath "${ANDROID_NDK:-$HOME/android/ndk}")
export ANDROID_NDK=$ndk
api=${ANDROID_API:-29}
abi=${ANDROID_ABI:-arm64-v8a}
gnat_llvm=$(abspath "${GNAT_LLVM:-$here/../../bin}")
out=$(abspath "${OUT:-$(mktemp -d)}")
qemu_dir=${QEMU_DIR:+$(abspath "$QEMU_DIR")}
adb=${ADB:-}
device_dir=/data/local/tmp/gnat-llvm-rts

case $abi in
  arm64-v8a)   target=aarch64-linux-android qemu_name=qemu-aarch64
               page=0x4000 linker=/system/bin/linker64 ptr=8 ;;
  armeabi-v7a) target=armv7a-linux-androideabi qemu_name=qemu-arm
               page=0x1000 linker=/system/bin/linker ptr=4 ;;
  x86_64)      target=x86_64-linux-android qemu_name=
               page=0x4000 linker=/system/bin/linker64 ptr=8 ;;
  *) echo "error: ANDROID_ABI=$abi: use arm64-v8a, armeabi-v7a or x86_64" >&2
     exit 1 ;;
esac
triple=$target$api
rts=$(abspath "${RTS:-$here/../../lib/gnat-llvm/$target/rts-android}")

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

[ -x "$gnat_llvm/llvm-gcc" ] ||
  die "no llvm-gcc in $gnat_llvm (set GNAT_LLVM)"
[ -f "$rts/target.atp" ] && [ -f "$rts/adalib/libgnat.a" ] ||
  die "no Android runtime in $rts (run \"make android\", or set RTS)"
[ -f "$rts/android.cgpr" ] || die "no $rts/android.cgpr"
export PATH=$gnat_llvm:$PATH

#  run_check WHAT LOG STATUS PATTERN COMMAND...: run COMMAND, save its
#  output in LOG, and check that it exits with STATUS and that its output
#  has a line matching PATTERN
run_check () {
  local what=$1 log=$2 status=$3 pattern=$4 st try
  shift 4
  for try in 1 2 3 4; do
    timeout 60 "$@" > "$log" 2>&1
    st=$?
    #  WSL may fail to start adb.exe when the host is busy
    grep -q "UtilAcceptVsock" "$log" || break
    sleep 2
  done
  tr -d '\r' < "$log" > "$log.tmp" && mv "$log.tmp" "$log"
  cat "$log"
  if [ "$st" = "$status" ] && grep -q -- "$pattern" "$log"; then
    pass "$what"
  else
    fail "$what (exit status $st, wanted $status)"
  fi
}

#  The runs of one executable: rts_check gets the three modes
run_all () {
  local where=$1 exe=$2
  shift 2
  case $exe in
    segv_notask*)
      if [ $where = qemu ]; then
        skip "$exe $where (SIGSEGV loops under $qemu_name)"
      else
        run_check "$exe $where" "$exe.$where.out" 0 "^done" "$@" ./$exe
      fi ;;
    hello*)
      run_check "$exe $where" "$exe.$where.out" 0 \
        "^hello from Ada on Android" "$@" ./$exe ;;
    rts_check*)
      if [ $where = qemu ]; then
        run_check "$exe nosignal $where" "$exe.$where.out" 0 \
          "^rts check: PASS" "$@" ./$exe nosignal
      else
        run_check "$exe $where" "$exe.$where.out" 0 \
          "^rts check: PASS" "$@" ./$exe
      fi
      run_check "$exe unhandled $where" "$exe.unhandled.$where.out" 1 \
        "^raised PROGRAM_ERROR : unhandled on purpose" "$@" ./$exe unhandled
      if [ $where = qemu ]; then
        skip "$exe segv $where (SIGSEGV loops under $qemu_name)"
      else
        run_check "$exe segv $where" "$exe.segv.$where.out" 1 \
          "^raised STORAGE_ERROR" "$@" ./$exe segv
      fi ;;
  esac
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
#  directory it can read
device_abis= stage= adb_cmd=()
if [ -n "$adb" ]; then
  set -f
  adb_cmd=($adb)
  set +f
  if ! device_abis=$(timeout 30 "${adb_cmd[@]}" shell getprop \
                       ro.product.cpu.abilist | tr -d '\r') ||
     [ -z "$device_abis" ]; then
    fail "device: $adb can't reach a device, no device runs"
    adb= adb_cmd=()
  else
    echo "device ABIs: $device_abis"
    case ${adb_cmd[0]} in
      *.exe)
        if [ -n "${ADB_STAGE:-}" ]; then
          stage=$ADB_STAGE
        else
          cmd=$(command -v cmd.exe || echo /mnt/c/Windows/System32/cmd.exe)
          win_temp=$(cd /mnt/c && "$cmd" /c echo %TEMP% 2> /dev/null |
                     tr -d '\r')
          stage=$(wslpath -u "$win_temp" 2> /dev/null || true)/gnat-llvm-rts
          [ "$stage" = /gnat-llvm-rts ] && stage=/mnt/c/Android/tmp-rts
        fi
        mkdir -p "$stage" || die "cannot create staging directory $stage" ;;
    esac
    free=$("${adb_cmd[@]}" shell df -k /data/local/tmp |
           awk 'END { print int($4 / 1024) }')
    [ "$free" -ge 1536 ] ||
      die "only $free MB free on the device, and this needs 1536 MB"
    trap device_cleanup EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM HUP
    "${adb_cmd[@]}" shell mkdir -p $device_dir
  fi
fi

#  Push $1 to the device, without its debug information
push () {
  local src=$out/stripped/$(basename "$1")
  mkdir -p "$out/stripped"
  "$ndkbin/llvm-strip" -o "$src" "$1" || return 1
  if [ -n "$stage" ]; then
    cp "$src" "$stage/" && src=$(wslpath -w "$stage/$(basename "$1")")
  fi
  local try status
  for try in 1 2 3 4; do
    timeout 60 "${adb_cmd[@]}" push "$src" $device_dir/ > /dev/null
    status=$?
    [ $status = 0 ] && break
    sleep 2
  done
  [ -z "$stage" ] || rm -f "$stage/$(basename "$1")"
  return $status
}

if [ -z "$qemu_name" ]; then qemu=
elif [ -n "$qemu_dir" ]; then qemu=$qemu_dir/$qemu_name
elif command -v $qemu_name > /dev/null; then qemu=$(command -v $qemu_name)
else qemu=$HOME/android/qemu/usr/bin/$qemu_name
fi

mkdir -p "$out"
cp "$here/rts_check.adb" "$here/segv_notask.adb" "$here/hello.adb" "$out"
cd "$out" || die "cannot enter $out"
echo "== $triple, runtime $rts (in $out)"

#  Builds: gnatmake PIE and static, gprbuild PIE
adaflags=${ADAFLAGS--O2}
exes=()
for main in hello rts_check segv_notask; do
  for kind in pie static; do
    exe=${main}_$kind
    largs=(--target=$triple)
    [ $kind = static ] && largs+=(-static)
    if llvm-gnatmake -q -f $adaflags --RTS="$rts" $main.adb -o $exe \
         -cargs --target=$triple -largs "${largs[@]}" > $exe.build.log 2>&1
    then
      exes+=($exe)
    else
      cat $exe.build.log
      fail "$exe: llvm-gnatmake build"
    fi
  done
done
#  -R: no run path, which would be this host's adalib
if llvm-gnatmake -q -f -R $adaflags --RTS="$rts" rts_check.adb \
     -o rts_check_shared -bargs -shared \
     -cargs --target=$triple -largs --target=$triple \
     > rts_check_shared.build.log 2>&1
then
  exes+=(rts_check_shared)
else
  cat rts_check_shared.build.log
  fail "rts_check_shared: llvm-gnatmake build"
fi
cat > hello_gpr.gpr << EOF
project Hello_Gpr is
   for Main use ("hello.adb");
   for Object_Dir use "obj-gpr";
   for Exec_Dir use ".";
   package Builder is
      for Executable ("hello.adb") use "hello_gpr";
   end Builder;
end Hello_Gpr;
EOF
if ! command -v gprbuild > /dev/null; then
  skip "hello_gpr: gprbuild build (no gprbuild on the PATH)"
elif gprbuild -q -p --config="$rts/android.cgpr" -Phello_gpr \
     > hello_gpr.build.log 2>&1; then
  exes+=(hello_gpr)
else
  cat hello_gpr.build.log
  fail "hello_gpr: gprbuild build"
fi

#  ELF checks: PIE or static, for Android, LOAD segments aligned to the
#  ABI's largest page size (16 KB for the 64-bit ones, 4 KB for armeabi-v7a),
#  TLS segment aligned to 8 words, as bionic requires of executables on Arm;
#  the shared runtime's libraries needed, no run path
lib_version=$(cd "$rts/adalib" && ls libgnat-*.so 2> /dev/null |
              sed -n 's/^libgnat-\(.*\)\.so$/\1/p' | head -1)
for exe in "${exes[@]}"; do
  "$readelf" -hldW $exe > $exe.elf
  ok=true
  case $exe in
    *_static) grep -q "Type: *EXEC" $exe.elf || ok=false
              grep -q "Requesting program interpreter" $exe.elf && ok=false ;;
    *) grep -q "Type: *DYN" $exe.elf || ok=false
       grep -q "interpreter: $linker]" $exe.elf || ok=false ;;
  esac
  for a in $(awk '$1 == "LOAD" { print $NF }' $exe.elf); do
    [ $((a)) -ge $((page)) ] && [ $((a % page)) -eq 0 ] || ok=false
  done
  for a in $(awk '$1 == "TLS" { print $NF }' $exe.elf); do
    [ $abi = x86_64 ] || [ $((a)) -ge $((8 * ptr)) ] || ok=false
  done
  case $exe in
    *_shared)
      for l in gnat gnarl; do
        grep -q "(NEEDED).*\[lib$l-$lib_version.so\]" $exe.elf || ok=false
      done ;;
  esac
  grep -E "\((NEEDED|RUNPATH|RPATH)\)" $exe.elf
  grep -qE "\((RUNPATH|RPATH)\)" $exe.elf && ok=false
  if $ok; then pass "$exe: ELF headers"; else fail "$exe: ELF headers"; fi
done

#  Host runs of the static executables
pid_max=$(cat /proc/sys/kernel/pid_max 2> /dev/null || echo 0)
for exe in "${exes[@]}"; do
  case $exe in *_static) ;; *) continue ;; esac
  if [ $ptr = 4 ] && [ "$pid_max" -gt 65535 ]; then
    skip "$exe on host (32-bit bionic needs pid_max <= 65535," \
         "here $pid_max)"
  elif [ $abi = x86_64 ]; then
    if [ "$(uname -s -m)" = "Linux x86_64" ]; then
      run_all host $exe
    else
      skip "$exe on host (not an x86_64 Linux host)"
    fi
  elif [ -x "$qemu" ]; then
    run_all qemu $exe "$qemu"
  else
    skip "$exe on host (no $qemu_name)"
  fi
done

#  Device runs: adb shell joins its arguments into one command line, and
#  exits with the remote command's status. rts_check_shared finds the
#  shared runtime through LD_LIBRARY_PATH.
if [ -n "$adb" ]; then
  case ,$device_abis, in
    *,$abi,*)
      for lib in "$rts"/adalib/libgna*-*.so; do
        push "$lib" || fail "$(basename "$lib"): adb push"
      done
      for exe in "${exes[@]}"; do
        if push "$out/$exe"; then
          run_all device $exe "${adb_cmd[@]}" shell \
            "cd $device_dir && chmod 755 $exe &&" \
            "LD_LIBRARY_PATH=$device_dir"
        else
          fail "$exe: adb push"
        fi
      done ;;
    *) skip "on device (device ABIs: $device_abis)" ;;
  esac
fi

echo "android rts: $passed passed, $failed failed, $skipped skipped" \
     "(output in $out)"
if [ $failed -gt 0 ]; then
  exit 1
elif ! compgen -G "$out/*.qemu.out" > /dev/null &&
     ! compgen -G "$out/*.host.out" > /dev/null &&
     ! compgen -G "$out/*.device.out" > /dev/null; then
  echo "android rts: NOTHING RAN (no executable was run)"
  exit 2
fi
