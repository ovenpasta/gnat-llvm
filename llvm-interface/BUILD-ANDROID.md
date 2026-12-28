# Ada programs and apps for Android

From nothing to an Ada program on a phone, and to an app, with a release of
GNAT-LLVM or with one built from sources. How the port works, and its limits,
are in [ANDROID.md](ANDROID.md).

| ABI | Target | For |
|-----|--------|-----|
| `arm64-v8a` | `aarch64-linux-android` | nearly all phones, and Google Play |
| `armeabi-v7a` | `armv7a-linux-androideabi` | older 32-bit phones |
| `x86_64` | `x86_64-linux-android` | the emulator on a PC |

The runtime, called `rts-android`, is GNAT's full one, tasking and exceptions
included. Programs need Android 10 (API level 29) or later.

## Prerequisites

On x86_64 Linux:

- **Android NDK r28 or later**, which has the C library, the linker and the C
  compiler. You need your own: of the NDK, GNAT-LLVM only has the few object files
  that are linked into its shared runtime (see `NOTICE` in each `rts-android`). r30 is the version that the runtimes
  are built and tested with:

  ```sh
  mkdir -p ~/android && cd ~/android
  curl -LO https://dl.google.com/android/repository/android-ndk-r30-linux.zip
  echo "5107f898313790e449e87eee2183d9a20602dee9  android-ndk-r30-linux.zip" | sha1sum -c
  unzip -q android-ndk-r30-linux.zip
  export ANDROID_NDK=$HOME/android/android-ndk-r30
  ```

  `ANDROID_NDK` must be set whenever you build for Android. (Without it,
  `ANDROID_NDK_ROOT`, `ANDROID_NDK_HOME` and `~/android/ndk` are tried.)
- **gprbuild** on the `PATH`, such as Alire's (`alr toolchain --select`) or
  one from [GNAT-FSF-builds](https://github.com/alire-project/GNAT-FSF-builds/releases).
- **adb**, from the
  [platform-tools](https://developer.android.com/tools/releases/platform-tools),
  and a device with USB debugging on, or the emulator.

For apps, also a JDK (17), and `build-tools` and a `platform` of the Android
SDK, which Android Studio or `sdkmanager` install.

## Get GNAT-LLVM

### From a release

Unpack `gnat_llvm-<version>-x86_64-linux.tar.gz`, 16.1.6 or later, from the
[releases](https://github.com/ovenpasta/gnat-llvm/releases) anywhere, and

```sh
export GNAT_LLVM_PREFIX=/path/to/gnat_llvm-<version>-x86_64-linux
export PATH=$GNAT_LLVM_PREFIX/bin:$PATH
```

With Alire, add the
[index](https://github.com/ovenpasta/alire-index-gnat-llvm), and then a crate
that depends on `gnat_llvm` has both variables set, in `alr build`, `alr exec`
and `eval "$(alr printenv)"`.

### From sources

Build the compiler as in the main [README](../README.md), which includes the
patches for Android, and then a runtime for each ABI, a few minutes each:

```sh
cd llvm-interface
make android                             # arm64-v8a
make android ANDROID_ABI=armeabi-v7a
make android ANDROID_ABI=x86_64
export GNAT_LLVM_PREFIX=$PWD
export PATH=$GNAT_LLVM_PREFIX/bin:$PATH
```

A runtime works with its API level or any higher one. `ANDROID_API` changes it
from 29 (31 is tested too). Below 29, thread-local variables work in another
way: that is untested, and takes a runtime of its own, with another name in
`ANDROID_RTSBASE`. `ANDROID_CFLAGS` is `-O2 -g`; the releases have `-O2`, for
a third of the size.

## A program on the device

`hello.adb`:

```ada
with Ada.Text_IO;

procedure Hello is
begin
   Ada.Text_IO.Put_Line ("hello from Ada on Android");
end Hello;
```

Without a project file, give the target to the compiler and to the linker:

```sh
RTS=$GNAT_LLVM_PREFIX/lib/gnat-llvm/aarch64-linux-android/rts-android
llvm-gnatmake --RTS=$RTS hello.adb \
  -cargs --target=aarch64-linux-android29 -largs --target=aarch64-linux-android29
```

With a project file, which needs nothing special, `android.cgpr` of the runtime
has all of that:

```sh
gprbuild --config=$RTS/android.cgpr -P hello.gpr
```

or `export GPR_CONFIG=$RTS/android.cgpr`, or with Alire
`alr build -- --config=$RTS/android.cgpr`. The project may have C sources too.
For a higher API level than 29, add `-XANDROID_API=31`.

Then:

```sh
adb push hello /data/local/tmp/
adb shell /data/local/tmp/hello
```

`-largs -static` makes a static executable. For x86_64, it also runs on the
Linux PC, and for arm64, under `qemu-aarch64`, but there exceptions raised by a
signal don't work. Host names and time zones only work on Android.

Several executables can share the runtime, `libgnat-16.so` and
`libgnarl-16.so` in `$RTS/adalib`, with `-bargs -shared` and `-R` (no run path)
for `llvm-gnatmake`. Push them too, and set `LD_LIBRARY_PATH`.

## An app

An app loads one shared library, with its Ada code and the runtime. The examples
are complete projects to start from. Copy them: they are in
`share/gnat-llvm/android/app` of a release, and in `llvm-interface/android/app`
here.

| Directory | Contents |
|-----------|----------|
| `lib/` | `gnat_android.gpr`, for all apps: `Android_App` starts the Ada runtime in the app's process, and `Android_Log` writes to logcat |
| `jni/` | Java that calls Ada, with strings, arrays, tasks and exceptions. `ada/jni.ads` is a small JNI binding |
| `native/` | a NativeActivity: no Java, the main loop is in Ada, and draws where the screen is touched |
| `run.sh` | builds both APKs without Gradle, and tests them on a device |

They are under the Apache License 2.0, so any app may use them. The Ada runtime, which
is linked in, is under the GPL with the GCC Runtime Library Exception, which allows for
apps under any licence.

To build both APKs, `jni.apk` and `activity.apk`:

```sh
cp -r $GNAT_LLVM_PREFIX/share/gnat-llvm/android/app myapp   # or android/app
cd myapp
export ANDROID_SDK=$HOME/Android/Sdk JAVA_HOME=/path/to/jdk
GNAT_LLVM=$GNAT_LLVM_PREFIX/bin OUT=$PWD/out ./run.sh
adb install out/jni.apk
```

`run.sh` ends with status 2 as it has no device to test on. `ANDROID_ABIS`
chooses the ABIs: `x86_64` for the emulator. With `ADB=adb`, it installs, tests
and uninstalls the apps.

### JNI

`jni/adajni.gpr` is the template of the library:

```sh
gprbuild -p --config=$RTS/android.cgpr -P jni/adajni.gpr \
  -XANDROID_ABI=arm64-v8a -XBUILD_DIR=$PWD/build
```

makes `build/arm64-v8a/adajni/lib/libadajni.so`. Java loads it with
`System.loadLibrary("adajni")`, which calls `JNI_OnLoad`. In Ada:

```ada
procedure Elaborate
with Import, Convention => C, External_Name => "adajniinit";

function On_Load (VM, Reserved : System.Address) return JNI.Int is
begin                                          --  exported as JNI_OnLoad
   Android_App.Initialize (Elaborate'Access);
   Android_Log.Log_Unhandled_Exceptions ("MyApp");
   Android_Log.Redirect_Standard_Output ("MyApp");    --  if wanted
   return JNI.Version_1_6;
end On_Load;
```

A native method is an Ada function with the convention C and the external name
`Java_<package>_<Class>_<method>`, which `exports.txt` lists as well.

With Android Studio, copy the library, stripped with the NDK's `llvm-strip`, to
`app/src/main/jniLibs/<ABI>/`, and Gradle packages it. If C++ code of the app
links with it, export its symbols too, and add it to `CMakeLists.txt`. **Both
are untested**:

```
# build.gradle.kts, in android { defaultConfig { ... } }
minSdk = 29
ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }

# CMakeLists.txt
add_library(adajni SHARED IMPORTED)
set_target_properties(adajni PROPERTIES IMPORTED_LOCATION
  ${CMAKE_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libadajni.so)
target_link_libraries(mycode adajni)
```

### NativeActivity

`native/adanative.gpr` compiles the NDK's `android_native_app_glue` with the Ada
code. The glue calls `android_main`, which is Ada, in a thread of its own, and
the name of the library is in `AndroidManifest.xml`. Build it as above.

### Rules

- **Elaborate explicitly**, from `JNI_OnLoad` or `android_main`, not with
  `Library_Auto_Init`. That runs inside `dlopen`, which holds a lock that the
  unwinder needs: a library-level task that raises an exception while it is
  activated would hang.
- **No exception may leave a native method.** Handle `others` in each one, and
  make a Java exception of it with `JNI.Throw`. Otherwise the process crashes,
  or on armeabi-v7a, hangs.
- **`android_main` must not end early**: the user interface waits for its thread.
  After an exception, go on with the events until the activity is destroyed. A
  new activity may start before the last one has ended, so keep its state out of
  global variables.
- **No finalization.** Android ends processes without notice, and the library
  can only be elaborated once in a process.
- **Put all Ada code of an app in one library**: each encapsulated library has a
  runtime of its own.
- A thread of Java that ends soon should call `Android_App.Release_Thread_At_Exit`
  in the Ada code, or its Ada data is never freed.
- An exception raised by a signal (an invalid address, a stack overflow) needs
  its handler in a caller of the subprogram that gets the signal, as everywhere
  with GNAT-LLVM.

## Troubleshooting

- `no Android NDK in ...`: set `ANDROID_NDK`.
- `no gprbuild on the PATH`: `android.cgpr` looks for gprbuild's own tools next
  to it.
- An app ends and says nothing: use `Android_Log`, and look at `adb logcat`.
  Unhandled exceptions are there as `unhandled Ada exception: raised ...`,
  followed by Android's crash report.
- `CANNOT LINK EXECUTABLE ... library "libgnat-16.so" not found`: the program uses
  the shared runtime; push it, and set `LD_LIBRARY_PATH`.
- Don't use `-flto`: the NDK has another LLVM.

## Tests

With `make android`, and `ADB` set to an adb command with its options (under
WSL, it may be the Windows `adb.exe`):

```sh
ADB="adb -s SERIAL" llvm-interface/android/run.sh               # arm64-v8a
ANDROID_ABI=x86_64 llvm-interface/android/run.sh       # on the PC, no device
ADB="adb -s SERIAL" llvm-interface/android/app/run.sh    # installs test apps
ADB="adb -s SERIAL" testsuite/gcc-acats/gcc_acats.py --target android
```

They need 1.5 GB free on the device, use at most 300 MB of it in
`/data/local/tmp`, and delete what they put there. Each script describes its
options.
