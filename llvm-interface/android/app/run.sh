#!/bin/bash
#  SPDX-License-Identifier: Apache-2.0
#
#  Ada in Android apps (ANDROID.md): build the two examples, jni/
#  (org.example.gnatllvm.jni, Java that calls Ada) and native/
#  (org.example.gnatllvm.activity, a NativeActivity in Ada), as APKs with the
#  libraries for each of ANDROID_ABIS, and check the libraries. With ADB set,
#  also install them, run them with each ABI of the device, check what they
#  write to its log, and uninstall them.
#
#  Usage: run.sh
#
#  Environment:
#    ADB           adb command, with options if needed, e.g. "adb -s SERIAL",
#                  which may be the Windows adb.exe under WSL: the APKs are
#                  then staged in a Windows directory
#    ADB_STAGE     that directory (default: %TEMP%\gnat-llvm-app)
#    ANDROID_ABIS  the ABIs, of arm64-v8a, armeabi-v7a and x86_64 (default: the
#                  first two)
#    ANDROID_NDK   NDK root (default: $HOME/android/ndk)
#    ANDROID_SDK   SDK root, with build-tools and a platform (default:
#                  $HOME/android/sdk)
#    JAVA_HOME     JDK (default: $HOME/android/jdk17)
#    GNAT_LLVM     directory with llvm-gcc (default: ../../bin)
#    KEYSTORE      key for signing (default: debug.keystore in OUT, made if it
#                  doesn't exist, only for tests)
#    OUT           build directory (default: a new temporary directory). The
#                  APKs are OUT/jni.apk and OUT/activity.apk
#
#  gprbuild must be on the PATH, and the runtimes of these ABIs made by "make
#  android". The device must be unlocked for the NativeActivity, which gets no
#  window otherwise: that is reported as SKIPPED.
#
#  Exit status: 0 if every check passed on the device, 1 if any failed, 2 if
#  nothing failed but some were not run.

set -u -o pipefail

abspath () {
  case $1 in
    /*) echo "$1" ;;
    *) echo "$PWD/$1" ;;
  esac
}

here=$(cd "$(dirname "$0")" && pwd)
export ANDROID_NDK=$(abspath "${ANDROID_NDK:-$HOME/android/ndk}")
sdk=$(abspath "${ANDROID_SDK:-$HOME/android/sdk}")
export JAVA_HOME=$(abspath "${JAVA_HOME:-$HOME/android/jdk17}")
gnat_llvm=$(abspath "${GNAT_LLVM:-$here/../../bin}")
out=$(abspath "${OUT:-$(mktemp -d)}")
keystore=$(abspath "${KEYSTORE:-$out/debug.keystore}")
read -r -a adb <<< "${ADB:-}"

tag=GnatLLVM
packages=(org.example.gnatllvm.jni org.example.gnatllvm.activity)
read -r -a abis <<< "${ANDROID_ABIS:-arm64-v8a armeabi-v7a}"
bionic=" libc.so libm.so libdl.so liblog.so libandroid.so "

passed=0 failed=0 skipped=0
pass () { echo "PASS: $*"; passed=$((passed + 1)); }
fail () { echo "FAIL: $*"; failed=$((failed + 1)); }
skip () { echo "SKIPPED: $*"; skipped=$((skipped + 1)); }
die () { echo "error: $*" >&2; exit 1; }

export PATH=$gnat_llvm:$JAVA_HOME/bin:$PATH
tools=$(ls -d "$sdk"/build-tools/* 2> /dev/null | sort -V | tail -1)
platform=$(ls -d "$sdk"/platforms/android-* 2> /dev/null | sort -V | tail -1)
ndkbin=$(ls -d "$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin | head -1)
[ -x "$tools/aapt2" ] || die "no build-tools in $sdk (set ANDROID_SDK)"
[ -f "$platform/android.jar" ] || die "no platform in $sdk"
[ -x "$JAVA_HOME/bin/javac" ] || die "no JDK in $JAVA_HOME"
command -v gprbuild > /dev/null || die "no gprbuild on the PATH"
mkdir -p "$out" || exit 1

############################################################################
#  Build
############################################################################

#  library PROJECT NAME ABI: build lib<NAME>.so, check it, and put a stripped
#  copy in $out/<NAME>/lib/<ABI>
library () {
  local project=$here/$1 name=$2 abi=$3 triple so problem= needed align
  case $abi in
    arm64-v8a)   triple=aarch64-linux-android ;;
    armeabi-v7a) triple=armv7a-linux-androideabi ;;
    x86_64)      triple=x86_64-linux-android ;;
    *) die "ANDROID_ABIS: $abi isn't arm64-v8a, armeabi-v7a or x86_64" ;;
  esac
  local rts=$gnat_llvm/../lib/gnat-llvm/$triple/rts-android
  [ -f "$rts/android.cgpr" ] ||
    die "no $rts (run \"make android ANDROID_ABI=$abi\")"
  gprbuild -q -p -j0 --config="$rts/android.cgpr" -P"$project" \
    -XANDROID_ABI=$abi -XBUILD_DIR="$out/build" || return 1

  so=$out/build/$abi/$name/lib/lib$name.so
  mkdir -p "$out/$name/lib/$abi"
  "$ndkbin/llvm-strip" -o "$out/$name/lib/$abi/lib$name.so" "$so" || return 1

  for needed in $("$ndkbin/llvm-readelf" -dW "$so" |
                  sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p'); do
    [[ $bionic == *" $needed "* ]] || problem+=" needs $needed;"
  done
  "$ndkbin/llvm-readelf" -dW "$so" | grep -qE "\((RUNPATH|RPATH|TEXTREL)\)" &&
    problem+=" has a run path or text relocations;"
  for align in $("$ndkbin/llvm-readelf" -lW "$so" |
                 awk '$1 == "LOAD" { print $NF }'); do
    [ $((align)) -ge 16384 ] || problem+=" LOAD aligned to $align;"
  done
  diff <("$ndkbin/llvm-nm" -D --defined-only "$so" |
         awk '{ sub(/@.*/, "", $3); print $3 }' | sort) \
       <(sort "$(dirname "$project")/exports.txt") ||
    problem+=" exports other symbols than exports.txt;"
  if [ -z "$problem" ]; then
    pass "lib$name.so, $abi: libraries needed, alignment, exported symbols"
  else
    fail "lib$name.so, $abi:$problem"
  fi
}

#  apk DIRECTORY NAME APK: package $out/<NAME>, with the manifest of DIRECTORY
apk () {
  local dir=$here/$1 name=$2 apk=$out/$3 files=(lib) sources classes
  rm -f "$apk" "$apk.tmp"
  "$tools/aapt2" link -o "$apk.tmp" --manifest "$dir/AndroidManifest.xml" \
    -I "$platform/android.jar" --debug-mode || return 1
  if [ -d "$dir/java" ]; then
    rm -rf "${out:?}/${name:?}/classes"
    mkdir -p "$out/$name/classes"
    mapfile -t sources < <(find "$dir/java" -name "*.java")
    javac -Xlint:all,-options -encoding UTF-8 -source 11 -target 11 \
      -classpath "$platform/android.jar" -d "$out/$name/classes" \
      "${sources[@]}" || return 1
    mapfile -t classes < <(find "$out/$name/classes" -name "*.class")
    "$tools/d8" --min-api 29 --lib "$platform/android.jar" \
      --output "$out/$name" "${classes[@]}" || return 1
    files+=(classes.dex)
  fi
  #  Libraries must not be compressed (0) to be used from the APK
  (cd "$out/$name" && jar -u -M -0 -f "$apk.tmp" "${files[@]}") &&
    "$tools/zipalign" -P 16 4 "$apk.tmp" "$apk" &&
    "$tools/zipalign" -c -P 16 4 "$apk" > /dev/null &&
    "$tools/apksigner" sign --ks "$keystore" --ks-pass pass:android "$apk" ||
    return 1
  rm -f "$apk.tmp" "$apk.idsig"
  pass "$3, $(stat -c %s "$apk") bytes"
}

echo "== build in $out"
if [ ! -f "$keystore" ]; then
  keytool -genkeypair -keystore "$keystore" -storepass android \
    -dname "CN=GNAT-LLVM test" -alias test -keyalg RSA -keysize 2048 \
    -validity 1000 2> /dev/null || die "cannot make $keystore"
fi
for abi in "${abis[@]}"; do
  library jni/adajni.gpr adajni $abi || die "can't build adajni for $abi"
  library native/adanative.gpr adanative $abi ||
    die "can't build adanative for $abi"
done
apk jni adajni jni.apk || die "can't make jni.apk"
apk native adanative activity.apk || die "can't make activity.apk"

############################################################################
#  Run
############################################################################

summary () {
  echo "android app: $passed passed, $failed failed, $skipped skipped" \
       "(output in $out)"
  [ $failed = 0 ] || exit 1
  [ $skipped = 0 ] || exit 2
  exit 0
}

if [ ${#adb[@]} = 0 ]; then
  skip "on a device (ADB is not set)"
  summary
fi

#  on_device COMMAND: as in ../checks/run.sh
on_device () {
  local text try
  for try in 1 2 3 4; do
    text=$(timeout 60 "${adb[@]}" shell "($1) 2>&1; echo \"[exit \$?]\"" \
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

#  The status of an app: installed, absent, or unknown if the device doesn't
#  say
app_status () {
  local text
  text=$(on_device "pm path $1; echo asked")
  case $text in
    package:*asked*) echo installed ;;
    asked*)          echo absent ;;
    *)               echo unknown ;;
  esac
}

#  uninstall PACKAGE: and check that it is gone
uninstall () {
  local try
  for try in 1 2 3 4 5; do
    case $(app_status $1) in
      absent)  return ;;
      unknown) break ;;            # after its own retries
    esac
    on_device "am force-stop $1; pm uninstall $1" > "$out/uninstall.log"
    [ "$(app_status $1)" = absent ] && return
    sleep 3
  done
  echo "WARNING: $1 may still be on the device ($(app_status $1)):" \
       "remove it with \"$ADB uninstall $1\"" >&2
  return 1
}

stage=
cleanup () {
  local p
  trap - EXIT
  for p in "${packages[@]}"; do
    uninstall $p || fail "$p: not uninstalled"
  done
  if [ -n "$stage" ]; then
    rm -f "$stage/jni.apk" "$stage/activity.apk"
    rmdir "$stage" 2> /dev/null
  fi
}

#  install APK ABI PACKAGE
install () {
  local file=$out/$1 log=$out/install.log
  if [ -n "$stage" ]; then
    cp "$file" "$stage/" && file=$(wslpath -w "$stage/$1") || return 1
  fi
  uninstall $3 || return 1
  timeout 180 "${adb[@]}" install --abi $2 "$file" < /dev/null > "$log" 2>&1
  [ "$(app_status $3)" = installed ] && return
  cat "$log"
  return 1
}

#  The log of the app since $since, only our tag
app_log () {
  on_device "logcat -d -v threadtime -T '$since' -s $tag:V" |
    grep -E "^[0-9-]+ [0-9:.]+ +[0-9]+ +[0-9]+ [A-Z] $tag *:"
}

#  From now on, app_log is about what happens next
mark_time () {
  since=$(on_device "date '+%m-%d %H:%M:%S.000'")
  since=${since%$'\n'}
}

#  start PACKAGE ACTIVITY PATTERN SECONDS: start the app, and wait until its log
#  has PATTERN. The log is then in $log.
start () {
  local end=$((SECONDS + $4))
  mark_time
  on_device "am start -n $1/$2" > "$out/start.log" ||
    { cat "$out/start.log"; return 1; }
  while :; do
    sleep 1
    log=$(app_log)
    grep -qE -- "$3" <<< "$log" && return
    [ $SECONDS -lt $end ] || return 1
  done
}

#  Count the PASS and FAIL lines of the app
count_results () {
  local where=$1 line
  while read -r line; do
    case $line in
      PASS:*) pass "$where: ${line#PASS: }" ;;
      FAIL:*) fail "$where: ${line#FAIL: }" ;;
    esac
  done < <(sed "s/^.* $tag *: //" <<< "$log")
}

#  expect_log WHAT PATTERN
expect_log () {
  if grep -qE -- "$2" <<< "$log"; then
    pass "$1"
  else
    echo "$log" | tail -20
    fail "$1: not in the log: $2"
  fi
}

#  crash_test ABI HOW SIGNAL PATTERN: end the app with HOW. Android must report
#  a crash with SIGNAL, and the report must have PATTERN.
crash_test () {
  local where="$1, crash \"$2\"" p=${packages[0]} reporter report i
  mark_time
  on_device "am instrument -w -e fail $2 $p/.SelfTest" > "$out/start.log"
  for i in 1 2 3 4 5 6 7 8 9 10; do
    #  crash_dump writes the report, in the log as a process of its own
    reporter=$(on_device "logcat -d -b crash -v threadtime -T '$since' \
                 -s DEBUG:F | grep -F '>>> $p <<<'" | awk 'END { print $3 }')
    [ -n "$reporter" ] && break
    sleep 1
  done
  if [ -z "$reporter" ]; then
    fail "$where: no crash report"
    return
  fi
  sleep 1
  report=$(on_device "logcat -d -b crash --pid=$reporter -T '$since' \
                        -s DEBUG:F")
  echo "$report" > "$out/crash.$1.$2.log"
  if grep -q "signal [0-9]* ($3)" <<< "$report" &&
     grep -qE -- "$4" <<< "$report"
  then
    pass "$where: crash report with $3 and \"$4\""
  else
    sed 's/^/  /' <<< "$report" | head -30
    fail "$where: crash report without $3 or \"$4\""
  fi
}

#  Not grep -q, which makes dumpsys complain
locked () {
  ! on_device "dumpsys power | grep mWakefulness=Awake" > /dev/null ||
    on_device "dumpsys window policy |
                 grep -E '^ *(mIsShowing|showing)=true'" > /dev/null
}

#  Tap the middle of the screen, but only if our window has the focus. If
#  another window keeps it, say which: the app gives up after 10 s. The dialog
#  about another app that crashed or doesn't answer stays until it is closed.
touch_app () {
  local focus= end=$((SECONDS + 9))
  while [ $SECONDS -lt $end ]; do
    focus=$(on_device "dumpsys window | grep mCurrentFocus")
    if [[ $focus == *"${packages[1]}/"* ]]; then
      on_device "input tap 400 800" > /dev/null
      return
    fi
    case $focus in
      *"Application Not Responding: "* | *"Application Error: "*)
        on_device "am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS" \
          > /dev/null ;;
    esac
    sleep 0.5
  done
  echo "info: not touched, another window has the focus: $focus"
}

device_abis=$(on_device "getprop ro.product.cpu.abilist") ||
  die "$device_abis"
device_abis=${device_abis%$'\n'}
echo "== device, ABIs $device_abis"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
case ${adb[0]} in
  *.exe)
    if [ -n "${ADB_STAGE:-}" ]; then
      stage=$ADB_STAGE
    else
      stage=$(cd /mnt/c && /mnt/c/Windows/System32/cmd.exe /c echo %TEMP% \
                2> /dev/null | tr -d '\r')
      stage=$(wslpath -u "$stage")/gnat-llvm-app
    fi
    mkdir -p "$stage" || die "cannot create staging directory $stage" ;;
esac

for abi in "${abis[@]}"; do
  if [[ ,$device_abis, != *,$abi,* ]]; then
    skip "$abi (not one of the device)"
    continue
  fi

  echo "== ${packages[0]}, $abi"
  if ! install jni.apk $abi ${packages[0]}; then
    fail "$abi: can't install jni.apk"
    continue
  fi
  start ${packages[0]} .MainActivity "handled in Ada" 10
  expect_log "$abi: activity" "sorted: \[1, 2, 3\]"
  mark_time
  on_device "am instrument -w ${packages[0]}/.SelfTest" > "$out/start.log"
  log=$(app_log)
  echo "$log" > "$out/jni.$abi.log"
  count_results "$abi"
  expect_log "$abi: self-test ended" "DONE: [0-9]+ passed, 0 failed"
  expect_log "$abi: Ada.Text_IO in the log" " I $tag *: a line from Ada.Text_IO"
  expect_log "$abi: end of a task in the log" \
    " E $tag *: task dies.*PROGRAM_ERROR : a task died on purpose"
  for how in unhandled thread; do
    #  In a 32-bit process, an exception that gets to Java hangs the thread
    [ $abi$how = armeabi-v7aunhandled ] && continue
    crash_test $abi $how SIGABRT \
      "Abort message: '?unhandled Ada exception: .*PROGRAM_ERROR : unhandled on"
    log=$(app_log)
    expect_log "$abi, crash \"$how\": exception in the log" \
      " F $tag *: unhandled Ada exception: .*PROGRAM_ERROR : unhandled on"
  done
  crash_test $abi abort SIGABRT "backtrace:"
  crash_test $abi fault SIGSEGV "fault addr 0x0*10( |$)"
  uninstall ${packages[0]} || fail "$abi: ${packages[0]} not uninstalled"

  echo "== ${packages[1]}, $abi"
  if locked; then
    skip "$abi: NativeActivity (unlock the device, and run this again)"
    continue
  fi
  if ! install activity.apk $abi ${packages[1]}; then
    fail "$abi: can't install activity.apk"
    continue
  fi
  #  More than once: they get the same process. The second one raises an
  #  exception in the main loop.
  on_device "run-as ${packages[1]} sh -c 'mkdir -p files; touch files/test'"
  for i in 1 2 3; do
    #  app_log starts at a whole second: not at the one in which the activity
    #  before this one ended, as its last lines look like those of this one
    [ $i = 1 ] || sleep 1
    start ${packages[1]} android.app.NativeActivity "PASS|FAIL|RESUME" 10
    touch_app
    for try in $(seq 15); do
      log=$(app_log)
      grep -qE "DONE: activity $i|ended after" <<< "$log" && break
      sleep 1
    done
    echo "$log" > "$out/activity.$abi.$i.log"
    count_results "$abi, activity $i"
    if [ $i = 2 ]; then
      expect_log "$abi, activity 2: ended after an error" "ended after an error"
    else
      expect_log "$abi, activity $i: ended, in the same process" \
        "DONE: activity $i"
    fi
  done
  uninstall ${packages[1]} || fail "$abi: ${packages[1]} not uninstalled"
done

cleanup
summary
