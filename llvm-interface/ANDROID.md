# Android: design and status

How GNAT-LLVM's Android port works, what it took, and what is left. To use it,
see [BUILD-ANDROID.md](BUILD-ANDROID.md).

## Status (December 2026)

| | arm64-v8a | armeabi-v7a | x86_64 |
|---|---|---|---|
| Full runtime (`make android`): static, PIC, shared | yes | yes | yes |
| Runtime tests | device | device | PC, static executables |
| ACATS 4: PASS / NA / TENTATIVE / failed | 2535 / 31 / 12 / 0 | 2535 / 31 / 12 / 0 | 2535 / 31 / 12 / 0 |
| Apps, JNI and NativeActivity | device | device | built, not run |
| In the releases, from 16.1.6 | yes | yes | yes |

Each of the 2578 ACATS tests has the outcome it has natively on x86_64 Linux.
The device is a OnePlus 7T (Android 12, kernel 4.14, 4 KB pages).

The phases of the plan: 1 (compile and link), 2 (runtime), 3 (validation) and 4
(apps) are done. Of phase 5, the x86_64 runtime, the packaging and the guide are
done. The CI workflow is written, but hasn't run yet.

What remains:

- **The first run of `.github/workflows/android.yml`**, which is also the first
  one of the x86_64 runtime and apps on Android itself, of dynamic x86_64
  executables, and of anything on Android 10 and 16.
- **arm64 hosts.** The releases for aarch64 Linux have no Android runtimes, as
  Google has no NDK for it. r31, now in beta, will have one.
- A device with 16 KB pages. All files have the alignment for it.
- API levels 21 to 28: the compiler supports their emulated TLS, but no runtime
  was built for them.
- Android Studio (Gradle, CMake) with an Ada library is documented, not tested.
- **Thread-local variables of a shared library in a Linux PIE**, a defect of the
  compiler that isn't fixed, on other targets than Android: in a PIE, an external
  thread-local variable of another unit is `external dso_local thread_local`, and so
  gets local-exec code, which Clang never makes for a declaration. It is wrong if the
  variable is in a shared library. (On Android it isn't `dso_local`, as below.)
- **Copy relocations** are only avoided for Android. Elsewhere, GNAT-LLVM still accesses
  external variables directly in a PIE, which needs them if the variable is in a shared
  library, while Clang always goes through the GOT. Doing the same everywhere would
  be cleaner, but changes the code of every native PIE.
- To report upstream: the patches below to GCC, and the bug of LLVM's
  `ARMFastISel` with `nest` parameters.

The upstream runtime is maintained with GCC's code, so each new version of GCC may take
more fixes.

## How it works

The Ada runtime for Android is AdaCore's, in GCC for ARM, and since GCC 15 for
aarch64. GNAT-LLVM compiles it with its own LLVM. The NDK has all the
rest: bionic, the unwinder (LLVM's libunwind), clang for the C files, and the
linker. Objects of both are only mixed as ELF; bitcode (LTO) must not be.

### The runtime

`Makefile.rtl` of GCC has the choice of units. `gcc-16-android-x86_64.patch`
adds x86_64 to the section for ARM and aarch64:

- As on aarch64: the 128-bit units, DWARF unwinding, and `s-linux`, since bionic
  has the same `struct sigaction` on 64-bit targets.
- From x86_64 Linux: `system.ads`, and `GNAT.SSE`. Not its `s-mudido`, `s-tsmona`
  and `s-trasym`, which Android doesn't have on aarch64 either, nor the vector
  functions of glibc.
- Floating point: C's `long double` has 128 bits on 64-bit Android, not the 80 of
  x87. LLVM's Ada types have no such one, so `Long_Long_Float` is `Long_Float`, its
  functions are those of `Long_Float` (`a-nallfl__wraplf`), and `a-nuauco__x86`
  is left out. `Interfaces.C.long_double` doesn't match C.
- `s-dorepr` is the version without fused multiply-add, which x86_64 may lack.
- The minimum size of a task's stack is 128 KB, as on aarch64
  (`s-parame__aarch64-linux`), not the 16 KB of x86_64 Linux: LLVM's unwinder and
  the signal frames of processors with AVX-512 take several of them.

### make android

A sub-make of `quicklib` whose variables describe Android, so that the native
runtime and the compiler's default target aren't touched. It makes, in
`lib/gnat-llvm/<target>/rts-android`:

    target.atp  ada_source_path  ada_object_path  adainclude/  include/
    android.cgpr               gprbuild configuration
    NOTICE  licenses/          what the shared libraries have of the NDK
    adalib/  libgnat.a     libgnarl.a       for executables
             libgnat_pic.a libgnarl_pic.a   for shared libraries
             libgnat-16.so libgnarl-16.so   shared

- The runtime is for `ANDROID_API` (29) or later, and so the API level isn't part
  of the directory's name.
- FSF gprbuild names the PIC libraries `libgnat.a` and can't give the shared ones
  a soname, so the rule renames the first, and links the second itself. They get
  LLVM's libunwind, parts of compiler-rt and bionic's start files from the NDK, which
  `android/notice.sh` lists from the linker's map, with the NDK's notices.
- `s-oscons` needs `-fno-integrated-as`, as clang's assembler rejects the text that
  `xoscons` reads.

### Nothing has an absolute path

The NDK is the user's, and a release is unpacked anywhere. So:

- `android/tool.sh` runs the tool that it is called as: one of the NDK in
  `ANDROID_NDK`, or gprbuild's `gprbind` and `gprlib`, found from the `gprbuild` on the
  `PATH`. `libexec/gnat-llvm/<target>/bin` has relative links to it.
- `llvm-gcc` links with `llvm-helper` in the directory of the `--target`, without the
  API level: one of these links, to the NDK's clang.
- `android.cgpr` names all files relative to itself (`Project_Dir`). It is a
  configuration for `--config`, as gprconfig knows no GNAT-LLVM for Android. gprbuild
  passes no `--RTS` then, so the file does, and it has no run path option, which
  would put the PC's directories in executables.

`make android` and a release have the same files, so the tests cover both.

### Releases

The tarball for x86_64 Linux has the three runtimes, without debug information, as
the native one, and the app examples in `share/gnat-llvm/android`. Each ABI adds 10
to 11.5 MB to 216 MB, 33 MB in all, of which the shared libraries are 1.6 to 1.9
MB: worth it for programs of several executables. Debug information of the static
libraries alone would double that; `make android` has it by default.

**NDK versions.** The runtimes are built with r30. Programs linked with r29 and r28c
pass `android/rts` on the device, for both Arm ABIs, and for x86_64 on the PC with
`testsuite/signal-exceptions`, and the apps build. r28 is the minimum, as the first
one that aligns `LOAD` segments to 16 KB by default, which newer devices and Google
Play ask for. r27d passes the same tests but for that alignment, which
`-Wl,-z,max-page-size=16384` would give; the project files of the apps have it
anyway. Older ones are untested.

### Code generation

As Clang does for the same target:

- TLS: emulated below API 29, TLSDESC on aarch64 (`Set_TLS_Options`).
- `+fix-cortex-a53-835769` on aarch64; `+sse4.2,+popcnt,+cx16` on x86_64. x18 is
  reserved by LLVM.
- No copy relocations, which bionic doesn't support: variables of other units go
  through the GOT (`Direct_Access_External_Data`).

Unlike Clang, no outlined atomics and no frame pointers. The first is only slower,
and the second matters for `simpleperf --call-graph fp`.

### Exceptions raised by a signal

The handler raises the exception, and the unwinder steps through the kernel's
signal frame. LLVM's libunwind takes the PC there for a return address when it looks
for the CFA, and goes wrong if the faulting instruction is the first after a change
of the stack pointer. So the handler moves the PC into the instruction, on aarch64
and on x86_64, as `init.c` has always done for ARM and Darwin.

As everywhere with GNAT-LLVM, only a handler in a caller of the subprogram that gets
the signal is sure to work: see the main README.

### Apps

`android/app/lib` has what an app needs beyond the runtime:

- **`Android_App.Initialize`** elaborates the library, and then shares `SIGSEGV`,
  `SIGBUS`, `SIGFPE` and `SIGILL` with the process: those from the library's own code
  go to Ada, all others to the handler from before, which makes crash reports. On
  arm64 only, a fault in a C function that Ada called directly is Ada's too. ART comes
  first in any case, through its libsigchain, so `NullPointerException` and
  `StackOverflowError` keep working. The other ABIs can't have it: on armeabi-v7a,
  bionic's `memcpy` has wrong unwind tables, and on x86_64, the return address may be
  anywhere on the stack. There, such a fault is a crash.
- `Android_App` always brings in the tasking runtime, as the one without tasks isn't
  safe with the several threads of an app.
- The runtime leaves `SIGABRT` alone, for crash reports, and aborts tasks with
  `SIGUSR2`, in every program.
- **`Android_Log`** writes unhandled exceptions, and standard output if wanted, to
  logcat. It isn't in the runtime, which also serves command-line programs.
- Threads that Ada didn't create are registered at their first call. The tasks
  declared in a subprogram that they call are waited for
  (`gcc-16-foreign-thread-tasks.patch`, for all targets). In return, an Ada main program
  that ends doesn't wait for such tasks of a thread that is still running.
- Libraries are linked with `-z nodelete`, as signal handlers point into them.
- On armeabi-v7a, an exception that gets to Java hangs: ART's 32-bit JNI stub has no
  unwind directives, and libunwind takes it for its own caller forever.

## Patches

In `patches/`, all candidates for GCC:

| `gcc-16-…` | Fixes |
|------------|-------|
| `android-aarch64-signal-pc` | exceptions raised by a signal, see above |
| `android-x86_64` | the target, and the same for it |
| `android-sysdep` | `Ada.Calendar` took every time as UTC, and `Get_Immediate` waited for the end of the line |
| `android-exetim-librt` | `Ada.Execution_Time` asked for `librt`, which bionic doesn't have |
| `android-abort-signal` | `SIGABRT`, see above |
| `android-arm-dorepr` | armeabi-v7a needed `fmaf`, and so the math library |
| `arm-clang-unwind-h` | `tracebak.c` redefined what Clang's `unwind.h` has |
| `arm-clang-raise-gcc` | exceptions on ARM: the EHABI personality routine with Clang, how LLVM writes the type table, forced unwinding with libunwind, and a signal in a function without a frame |
| `foreign-thread-tasks` | see above |
| `interrupt-server-end` | a program with an interrupt handler could end with `invalid pthread_t … passed to pthread_kill` |

In the compiler: `Avoid_Broken_Fast_ISel` turns LLVM's fast instruction selector off
for ARM, where it takes the static link from the wrong register.

## Differences and limits

- `Long_Long_Float` is `Long_Float`.
- `select ... then abort` interrupts a computation only at an abort completion
  point, as with GNAT everywhere with this exception model.
- `-fstack-check` raises `Storage_Error` for an object of more than 2.5 MB on the
  stack, as GNAT-LLVM does everywhere.
- `SIGUSR2` is reserved in `Ada.Interrupts`, and `kill -USR2` has no effect on a program
  with tasks. In an app, `Ada.Interrupts` is of little use: Java's threads don't
  block the signals.
- The locale is unknown (`ZZ`, `und`), as `setlocale` of bionic doesn't say.
- `Interfaces.C.long_double` has 64 bits, and C's 128 on the 64-bit ABIs. This is so for
  aarch64 Linux too.
- Linking with the shared runtime warns `argument unused during compilation:
  '-shared-libgcc'`, which is harmless.
- An exception takes about 0.2 ms in an app on arm64: the unwinder goes through all
  libraries of the process.

## Tests

`android/run.sh` runs the first three, and `testsuite/signal-exceptions`:

| Test | Checks |
|------|--------|
| `android/smoke` | code without a runtime: TLS, x18, ELF headers |
| `android/rts` | exceptions, tasks, signals, with static, PIE and shared executables, by `llvm-gnatmake` and gprbuild; alignment of `LOAD` (16 KB) and `TLS` |
| `android/checks` | files, processes, time zones, sockets, tasking, finalization, numbers: the output must be the same as natively |
| `android/app` | both apps: the libraries, a self-test on the device, crash reports |
| `testsuite/gcc-acats`, `--target android` | ACATS 4, in batches on the device |

Where they run:

- **A device or emulator**, through `ADB`. Under WSL, it may be the Windows
  `adb.exe`. The NativeActivity needs the screen unlocked; the test of `jni/` is an
  `Instrumentation`, as Android freezes apps started behind a locked screen.
- **An x86_64 Linux PC**, for x86_64: static executables run directly, exceptions
  raised by a signal included. Without Android's services, there are no host names
  and no time zones: `socket_check` and most of `time_check` are skipped. ACATS takes
  `--on-host`.
- **`qemu-aarch64`**, static arm64 executables, but not exceptions raised by a signal:
  its vDSO has a signal trampoline without an unwind entry, and `.eh_frame` data
  without an end, which libunwind runs past.
- armeabi-v7a and i686 need a kernel with `pid_max` up to 65535 (32-bit bionic aborts
  otherwise), so they only run on a device. To debug a static one on a PC, run
  `qemu-arm -g PORT` in a PID namespace with a lower limit, and connect the NDK's `lldb.sh`:

      echo 32768 > pidmax
      unshare -Urmpf --mount-proc bash -c \
        'mount --bind pidmax /proc/sys/kernel/pid_max && exec qemu-arm -g 1234 ./program'

Some ACATS tests print other text than natively, with the same outcome: `cxah001` (the
number of environment variables), `cxaj001` (the locale), `cxg2001` and `cxg2011` (the
digits of `Long_Long_Float`), and `c94020a` now and then anywhere.

### CI

`.github/workflows/android.yml` builds the compiler and the three runtimes in the
container of the other workflows, runs the arm64 tests that qemu can, and then
all of the above for x86_64 in Google's emulator: Android 16, and then Android 10,
the oldest version, without the apps and ACATS. `packaging/ci/android-sdk.sh`
installs the NDK, the SDK and the emulator, with fixed versions and checksums,
without `sdkmanager`.

It runs on every push to master and on pull requests, as the others: most of what can break Android
is in the compiler. Changes of documentation, WebAssembly and releases alone don't
start it. The estimate is 50 to 70 minutes, from the times of the other workflows,
and the limit 120.
It needs about 17 GB, and stops at once with less than 20
GB free. Nothing is cached: the NDK and the images are downloads from Google either way, and
the compiler must be built.

## Alternatives

- **GCC's GNAT as a cross compiler**, with the same runtime. The NDK has had no GCC
  since r18, so it takes one's own binutils, GCC and libgcc on headers made for clang.
- **GNAT Pro** of AdaCore has Android and iOS, in its Assurance and Enterprise editions:
  [cross platforms guide](https://docs.adacore.com/gnat_ugx-docs/html/gnat_ugx/gnat_ugx.html).
- Older community ports (GNATDroid, `ids1024/ada-android`, `gcc_termux`) are all
  unmaintained.
