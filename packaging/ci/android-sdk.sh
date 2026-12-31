#!/bin/bash
#  Install what Google distributes for the Android builds and tests, in
#  directories of its own, and run its emulator. The packages have fixed
#  versions; the SHA-1 checksums are those of Google's repository (in
#  repository2-3.xml and sys-img2-3.xml), which has no others. Using them
#  means accepting the Android SDK licence.
#
#  Usage: android-sdk.sh ndk             the NDK, in ANDROID_NDK
#         android-sdk.sh app             build-tools and platform for APKs
#         android-sdk.sh emulator API... adb, the emulator, and its system
#                                        images for these API levels
#         android-sdk.sh start API       start the emulator, and wait for it
#         android-sdk.sh stop            stop it, and delete its virtual device
#
#  Environment:
#    ANDROID_NDK        directory for the NDK, which must not exist
#    ANDROID_SDK        directory for all the rest
#    ANDROID_EMULATOR_HOME  directory for the emulator's virtual devices and
#                       its log (default: ANDROID_SDK/home)
#
#  Needs curl and unzip, and for the emulator, x86_64 Linux with /dev/kvm.

set -eu -o pipefail

URL=https://dl.google.com/android/repository
serial=emulator-5554

#  get FILE SHA1 DIRECTORY: unpack URL/FILE, which has one directory at the
#  top, as DIRECTORY
get () {
  if [ -e "$3" ]; then
    echo "$3 exists already"
    return
  fi
  mkdir -p "$(dirname "$3")"
  work=$(mktemp -d "$(dirname "$3")/get.XXXXXX")
  trap 'rm -rf "$work"' EXIT
  curl -sSfL --retry 5 --retry-all-errors -o "$work/package.zip" "$URL/$1"
  echo "$2  $work/package.zip" | sha1sum -c -
  mkdir "$work/content"
  unzip -q "$work/package.zip" -d "$work/content"
  rm "$work/package.zip"
  mv "$work"/content/* "$3"
  rm -rf "$work"
  trap - EXIT
}

step=${1:-}
[ $# = 0 ] || shift
if [ "$step" != ndk ]; then
  sdk=${ANDROID_SDK:?}
  adb=$sdk/platform-tools/adb
  export ANDROID_SDK_ROOT=$sdk ANDROID_HOME=$sdk
  export ANDROID_EMULATOR_HOME=${ANDROID_EMULATOR_HOME:-$sdk/home}
  export ANDROID_AVD_HOME=$ANDROID_EMULATOR_HOME/avd
  log=$ANDROID_EMULATOR_HOME/emulator.log
  running=$ANDROID_EMULATOR_HOME/gnat-llvm.running
fi

#  Whether adb knows a device at our port, in any state
listed () {
  [[ $("$adb" devices) == *"$serial"* ]]
}

#  alive PID: not if it is only waiting for its parent, which in a container
#  may never ask for it
alive () {
  [ -d "/proc/$1" ] && ! grep -qs "^State:.*Z" "/proc/$1/status"
}

die () {
  echo "error: $*" >&2
  exit 1
}

case $step in
  ndk)
    get android-ndk-r30-linux.zip 5107f898313790e449e87eee2183d9a20602dee9 \
      "${ANDROID_NDK:?}" ;;

  app)
    get build-tools_r35.0.1_linux.zip \
      e009a9b188cfeb1d2b4c318ab5cb4f1ddc368861 "$sdk/build-tools/35.0.1"
    get platform-35_r02.zip 0bb560a90a7a2cbd0dd8348224d518b638fe7949 \
      "$sdk/platforms/android-35" ;;

  emulator)
    get platform-tools_r37.0.3-linux.zip \
      e1579b288a7ae4e9bc28dedec6a154d78b3c04ed "$sdk/platform-tools"
    get emulator-linux_x64-16970787.zip \
      5f7314368fc6c05c937f6991bb4106214dc389e7 "$sdk/emulator"
    for api; do
      case $api in
        29) file=x86_64-29_r08-linux.zip
            sum=e4b798d6fcddff90d528d74ef22ce3dd4a2ca798 ;;
        36) file=x86_64-36_r02.zip
            sum=829c076e8ff448a336097ae25a355b495ba36e2c ;;
        *) die "no system image known for API level $api" ;;
      esac
      get "sys-img/android/$file" "$sum" \
        "$sdk/system-images/android-$api/default/x86_64"
    done ;;

  start)
    api=$1
    name=gnat-llvm-api$api
    avd=$ANDROID_AVD_HOME/$name
    #  Another emulator would answer in place of ours
    if listed || (: < /dev/tcp/127.0.0.1/${serial#*-}) 2> /dev/null; then
      die "an emulator, or something else, uses the port of $serial already"
    fi
    #  What avdmanager would write, which needs Java
    mkdir -p "$avd.avd"
    cat > "$avd.ini" << EOF
avd.ini.encoding=UTF-8
path=$avd.avd
target=android-$api
EOF
    cat > "$avd.avd/config.ini" << EOF
AvdId=$name
abi.type=x86_64
tag.id=default
image.sysdir.1=system-images/android-$api/default/x86_64/
hw.cpu.arch=x86_64
hw.cpu.ncore=4
hw.ramSize=3072
hw.lcd.width=720
hw.lcd.height=1280
hw.lcd.density=320
hw.keyboard=yes
hw.gpu.enabled=yes
hw.gpu.mode=swiftshader_indirect
disk.dataPartition.size=4G
EOF
    nohup "$sdk/emulator/emulator" -avd "$name" -port ${serial#*-} \
      -accel on -gpu swiftshader_indirect -no-window -no-audio -no-boot-anim \
      -no-snapshot -no-metrics > "$log" 2>&1 &
    pid=$!
    echo "$pid $name" > "$running"

    #  Ready when it has booted and its package manager answers
    # shellcheck disable=SC2016
    ready='[ "$(getprop sys.boot_completed)" = 1 ] && pm path android'
    while :; do
      if ! alive $pid; then
        tail -50 "$log" >&2
        die "the emulator ended"
      elif timeout 10 "$adb" -s $serial shell "$ready" > /dev/null 2>&1; then
        break
      elif [ $SECONDS -gt 600 ]; then
        tail -50 "$log" >&2
        die "the emulator isn't ready after $SECONDS s"
      fi
      sleep 2
    done
    found=$("$adb" -s $serial shell getprop ro.build.version.sdk | tr -d '\r')
    [ "$found" = "$api" ] || die "$serial has API level $found, not $api"
    #  For the test of the NativeActivity: awake and unlocked
    "$adb" -s $serial shell "svc power stayon true; input keyevent WAKEUP
                             wm dismiss-keyguard; input keyevent MENU"
    #  Right after booting, the launcher may be too slow to answer. The dialog
    #  that says so would keep the focus, and the app under test gets no touch:
    #  show no such dialogs, and close one that is there already.
    "$adb" -s $serial shell "settings put global hide_error_dialogs 1
      am broadcast -a android.intent.action.CLOSE_SYSTEM_DIALOGS" > /dev/null
    echo "emulator with API level $api ready after $SECONDS s" ;;

  stop)
    [ -f "$running" ] || die "no emulator of \"start\" is running"
    read -r pid name < "$running"
    "$adb" -s $serial emu kill || true
    #  Its port must be free for the next one
    for _ in $(seq 60); do
      listed || alive "$pid" || break
      sleep 1
    done
    ! listed || die "$serial is still there"
    ! alive "$pid" || die "the emulator, $pid, hasn't ended"
    rm -rf "$ANDROID_AVD_HOME/${name:?}.avd" "$ANDROID_AVD_HOME/$name.ini"
    rm "$running" ;;

  *)
    echo "usage: android-sdk.sh ndk|app|emulator|start|stop, see its comment" >&2
    exit 1 ;;
esac
