# Android Target: Investigation and Plan

Status: **Phase 1 done**, including the run on a device (December 2026);
see "Phase 1 status" and "Test environment" below.

This document records what it takes to make GNAT-LLVM produce Ada code that
runs on Android, what already exists, and a phased plan to get there. It also
covers the alternatives (a stock GCC-based GNAT cross compiler, AdaCore's
commercial product) for comparison.

## Summary

- Android is a realistic target for GNAT-LLVM, starting with **aarch64**
  (`aarch64-linux-android`, API level 29 or later).
- The hard part, the full Ada runtime port to Android/bionic, is **already
  upstream in GCC** (`gcc/ada/Makefile.rtl`, "ARM and AARCH64 Android"),
  contributed by AdaCore. The aarch64 part landed in October 2024 (GCC 15).
  GCC 16.1, the front end we build against, has it.
- LLVM already handles the Android target (code generation, PIE, TLS
  defaults), and the NDK's clang supplies bionic, the unwinder and the linker.
- What is missing is mostly **build glue in this repository**, an
  on-device test loop, and the **app-integration story** (JNI or
  NativeActivity, packaging into an APK). The TLS defaults (gap 6) are fixed.
- No ready-made open-source Ada toolchain for Android exists today. The
  community efforts (GNATDroid/GNAT-AUX, the `ids1024/ada-android` Docker
  image, the `gcc_termux` GNAT packages) are all 5 or more years old. AdaCore
  sells GNAT Pro for Android and iOS, Assurance/Enterprise editions only.

## What already exists

### In the GCC 16 Ada front end and runtime (`gnat_src`)

`Makefile.rtl` has a target-pairs section matching
`arm% aarch64` × `linux-android%`:

| Unit | Android variant |
|------|-----------------|
| `s-osinte.ads` | `libgnarl/s-osinte__android.ads` |
| `s-intman.adb` | `libgnarl/s-intman__android.adb` |
| `s-linux.ads` | `libgnarl/s-linux__android-aarch64.ads` / `-arm.ads` |
| `s-taprop.adb` | `libgnarl/s-taprop__linux.adb` |
| `s-tpopsp.adb` | `libgnarl/s-tpopsp__tls.adb` (task self via TLS) |
| `s-parame.adb` | `libgnat/s-parame__aarch64-linux.adb` |
| `system.ads` | `libgnat/system-linux-arm.ads` (size-generic) |
| extra objects | `sigtramp-android.o` (signal → exception CFI trampoline) |

On aarch64 it also selects `EH_MECHANISM=-gcc` (DWARF unwinding, as on
Linux) and the 128-bit integer units. On 32-bit ARM it selects `-arm` (ARM
EHABI). `init.c`, `adaint.c`, `sysdep.c`, `errno.c`, `gsocket.h`,
`terminals.c` and `s-oscons-tmplt.c` all have `__ANDROID__` branches.

There is **no x86_64 or i686 Android section**. An `x86_64-linux-android`
triple would fall into the glibc Linux section (`%x86_64 linux%`) and pick
the wrong OS interface.

### In GNAT-LLVM

- `--target=<triple>` is accepted and normalized
  (`gnatllvm-codegen.adb`), and LLVM 21 knows `aarch64-linux-android<API>`.
- `Has_Default_PIE` (`llvm_wrapper.cc`) uses `Triple::isOSLinux()`, which is
  true for Android, so code is PIE by default, as Android requires.
- The native `aarch64-linux-gnu` toolchain and full runtime are already built
  in the release workflow (arm64 runner), so aarch64 code generation,
  `raise-gcc.c` and DWARF exception handling are proven on Linux.
- The `$(LIBEXEC_DIR)` rule in `Makefile` already supports a
  target-specific clang: it symlinks `$(target)-clang` as `llvm-helper`, which
  `llvm-gcc` then uses for linking. The NDK ships exactly such wrappers
  (`aarch64-linux-android29-clang`).
- Separate runtimes with their own `target.atp`, selected with
  `--RTS=<root>` (see `SEPARATE-RUNTIMES.md`), already exist for wasm32. An
  Android runtime fits the same model.

## Gaps found

1. **The Makefile can't do a cross runtime build yet.** `target` comes from
   `gcc -dumpmachine` and `llvm_target` from `clang -dumpmachine`. Both must
   be overridable to the Android triple, and `CROSSGCC`/`OSCONS_CC` must
   point at the NDK clang.
2. **`target_os` mismatch.** The Makefile splits `aarch64-linux-android` into
   `target_vendor=linux`, `target_os=android`, but `Makefile.rtl` matches
   `linux-android%`. Without forcing `target_os=linux-android`, the Android
   section is not selected.
3. **`target.atp` is generated for the host.** `quicklib` runs
   `$(ADAC) -c -gnatet=...` without `--target`, so the file describes the
   default triple, not Android.
4. **The `automated` rule skips Android.** It builds the static-pic and shared
   variants only when `target_os` is exactly `linux`. Android apps load Ada
   code from a `.so`, so `libgnat_pic.a`/`libgnarl_pic.a` are what matter
   most.
5. **gprbuild/gprconfig.** `gprbuild --target=aarch64-linux-android` needs a
   compiler description: `llvm-gcc` for Ada, NDK clang for C,
   `llvm-ar`/`llvm-ranlib` as archiver. `build-toolchain.sh` notes that
   gprbuild silently skips `libgnat.a` when it knows no archiver for the
   triple.
6. **Emulated TLS is never enabled** (fixed in Phase 1). The target
   machine comes from LLVM-C's `LLVMCreateTargetMachineWithOptions`
   (`gnatllvm-codegen.adb`), which starts from a default `TargetOptions`, so
   `EmulatedTLS` and `EnableTLSDESC` are false. (`LLVMCreateTargetMachineWithABI`
   in `llvm_wrapper2.cc` does the same, but nothing calls it.) Clang instead
   uses `Triple::hasDefaultEmulatedTLS()` (true for Android before API 29)
   and `Triple::hasDefaultTLSDESC()` (true for AArch64, Android RISC-V and
   Fuchsia). Targeting API 29+ avoids the problem; mirroring Clang fixes it
   for older APIs too.
7. **No x86_64 Android runtime section** (see above). This matters for the
   emulator and for CI.
8. **No on-device test runner.** The testsuite knows native, WASI (node) and
   GCC runners, not `adb`.
9. **App integration doesn't exist**: no examples, no project templates, and
   no logcat output. In an APK, stdout/stderr go nowhere, so `Text_IO` and
   the last-chance handler are invisible.

## Plan

Sizes are rough relative effort: S (hours), M (a few days), L (a week or
more).

### Phase 0: Decisions and prerequisites (S)

- Minimum API level: **29** (Android 10, native ELF TLS). Google Play
  already requires much newer `targetSdk`, and `minSdk 29` still covers the
  vast majority of devices.
- First ABI: **arm64-v8a** (`aarch64-linux-android`). Play requires 64-bit,
  and it's the ABI closest to the already-working `aarch64-linux-gnu`.
- NDK: **r28 or later** (16 KB page alignment by default; r28 is LLVM 19
  based, r30, the one tested, is clang 21 based).
  GNAT-LLVM keeps emitting objects with its own LLVM 21. The NDK clang only
  compiles the runtime's C files and links. Plain ELF objects mix fine across
  LLVM versions; **LTO/bitcode across the two must be avoided.**
- Configuration knobs: `ANDROID_NDK`, `ANDROID_API` (default 29),
  `ANDROID_ABI`.

### Phase 1: Compile and link a trivial program (S)

- `llvm-gcc -c --target=aarch64-linux-android29` a no-runtime unit (as in the
  release workflow's cross smoke test), and link it with
  `aarch64-linux-android29-clang`.
- Set `EmulatedTLS` and `EnableTLSDESC` in the target machine from the
  triple's defaults, as Clang does (gap 6). Check that the native and wasm
  outputs are unchanged.
- Add a release-workflow cross smoke entry for `aarch64-linux-android29`.

**Done when:** a C `main` calling an Ada function runs on a device via
`adb push … /data/local/tmp && adb shell`.

#### Phase 1 status

Done. **The "done when" is met** on a OnePlus 7T (HD1903, Android 12, API
31, kernel 4.14, 4 KB pages; ABIs `arm64-v8a,armeabi-v7a,armeabi`): the PIE
and the static smoke executables print `android smoke: PASS` and exit 0,
pushed and run by `android/smoke/run.sh` through the Windows `adb.exe`.
That holds for `aarch64-linux-android29`, for `aarch64-linux-android21`
(emulated TLS) and for `armv7a-linux-androideabi29` and `…21`.

- `Set_TLS_Options` (`llvm_wrapper.cc`, called from `gnatllvm-codegen.adb`
  right after the target machine is created) sets `EmulatedTLS` and
  `EnableTLSDESC` from the triple, as Clang and llc do. As in Clang,
  `-femulated-tls`/`-fno-emulated-tls` override the first, and
  `-mtls-dialect=desc|gnu2` or `trad|gnu` the second. The unused
  `LLVMCreateTargetMachineWithABI` (`llvm_wrapper2.cc`) applies the triple
  defaults too, and now passes a `Triple` (no more deprecation warning).
- With `--target=aarch64-linux-android21`, thread-local variables now go
  through `__emutls_get_address` and the executable has no `PT_TLS`; with
  API 29 the code is unchanged (ELF TLS; local-exec in a PIE, TLSDESC with
  `-fPIC`). The smoke unit built with `-fPIC` into a `libsmoke.so` by the
  NDK clang gets an `R_AARCH64_TLSDESC` relocation (built, not run).
- Other triples whose TLS code changes, now as in Clang: `-fPIC` code for
  `riscv64-linux-android` and for x86_64 Fuchsia uses TLSDESC instead of
  `__tls_get_addr`; OpenBSD, Cygwin and OHOS use emulated TLS.
- `Get_Features` adds the defaults Clang's driver adds:
  `+fix-cortex-a53-835769` on aarch64 Android and OHOS, and on Fuchsia when
  the CPU is generic or `cortex-a53` (`-mno-fix-cortex-a53-835769` turns
  it off); `+sse4.2,+popcnt,+cx16` on x86_64 Android, `+ssse3` on i686
  Android. The target-features string no longer ends with a comma.
- `-mtune=` used to be ignored (it dereferenced a null CPU and the error
  was swallowed); it now sets the `tune-cpu` attribute, as Clang does,
  without changing the instruction set.
- Unchanged output: the assembly and object code are byte-identical before
  and after for the smoke unit on `x86_64-pc-linux-gnu`, `wasm32` and
  `aarch64-linux-gnu` (PIE and `-fPIC`), and for 10 runtime units
  (`s-taprop`, `a-textio`, `a-except`, `g-socket`, ...) compiled native,
  for `wasm32` and for `aarch64-linux-gnu` (28 unit/target pairs). Only
  the IR's target-features string changes (no trailing comma).
- `aarch64-linux-android29` and `x86_64-linux-android29` are in the
  release workflow's cross smoke test.
- `android/smoke/` holds the smoke test: an Ada unit compiled with
  `-gnatp` and a C `main` linked by the NDK clang, as a PIE and as a static
  executable, for aarch64, x86_64, armv7a and i686. The Ada code has a
  thread-local counter, is used directly as a `pthread_create` start
  routine by 4 threads, and has a function using every register it may,
  while the C side checks that x18 survives it. See "Test environment".

Code generation defaults for `aarch64-linux-android29`, compared with Clang
21 (Debian) and the NDK r30 clang (`-### -c`, and the IR and assembly):

| Setting | GNAT-LLVM | Clang / NDK clang | Action |
|---------|-----------|-------------------|--------|
| CPU | `generic` | `generic` | none |
| Features | `+neon,+v8a` | `+v8a,+fp-armv8,+neon` (`+fp-armv8` is implied by `+neon`) | none |
| Cortex-A53 erratum 835769 | was off | `+fix-cortex-a53-835769` on Android | **added** |
| Outline atomics | off | NDK only: `+outline-atomics` | left (speed only; needs `__aarch64_*` helpers, which NDK compiler-rt has) |
| x18 | reserved | reserved | none: LLVM reserves it for any Android triple (no feature needed); checked in the assembly and at run time |
| PIC/PIE | PIC 2, PIE 2 | `-pic-level 2 -pic-is-pie` | none |
| Emulated TLS | was never | API < 29 | **fixed** (gap 6) |
| TLSDESC | was off (AArch64 uses it anyway) | on | **fixed**; no change to aarch64 code |
| Frame pointer | none | `non-leaf` | left: same as GNAT-LLVM on `aarch64-linux-gnu`; Android unwinds with `.eh_frame`, so it only matters for frame-pointer profiling (`simpleperf --call-graph fp`) |
| `uwtable` module flag | none | async (2) | left: same as on Linux, where the runtime and exceptions work; revisit in Phase 3 if signal-raised exceptions fail |

For `x86_64-linux-android29` the NDK clang passes CPU `x86-64` (as we do),
the features `+sse4.2,+popcnt,+cx16` (now added), and the same
`-mframe-pointer=non-leaf -funwind-tables=2` as on aarch64 (left, as in
the table). For i686 Android, Clang's CPU is `i686` and ours stays
`pentium4` (GNAT-LLVM's x86 default), a superset; left as is.

### Phase 2: Full Ada runtime `rts-android` (M)

- Add a `make android` target (sibling of `make wasm`) that drives the
  existing `quicklib` path with:
  - `target=aarch64-linux-android`, `target_os=linux-android` (gap 2),
  - `llvm_target=aarch64-linux-android`, or `…$(ANDROID_API)`; decide whether
    the API level belongs in the directory name,
  - `CROSSGCC`/`OSCONS_CC` = NDK clang with `--target` and the NDK sysroot,
  - `target_clang` = NDK `aarch64-linux-android$(ANDROID_API)-clang`, so
    `$(LIBEXEC_DIR)` sets up the link helper.
- Pass `--target` when generating `target.atp` (gap 3).
- Build the **static-pic** (and optionally shared) variants for Android, by
  extending the `linux` branch of `automated` (gap 4).
- Provide gprconfig knowledge or a `.cgpr` for the runtime build (gap 5).
- Install it as `lib/gnat-llvm/aarch64-linux-android/rts-android/`
  (`target.atp`, `ada_source_path`, `ada_object_path`, `adainclude/`,
  `adalib/`), per `SEPARATE-RUNTIMES.md`.

**Done when:** `llvm-gnatmake --target=aarch64-linux-android29
--RTS=<rts-android> hello.adb` gives a PIE executable that runs on a device.

### Phase 3: Validation on device (M)

Run on a real arm64 device or an arm64 emulator image, through `adb shell`:

- Text_IO, Calendar, command line, environment, `GNAT.OS_Lib`.
- Exceptions: raise/handle, re-raise, `Exception_Information`, finalization
  during propagation, and **signal-raised exceptions** (null dereference,
  division by zero, `-fstack-check` stack overflow), which exercise
  `sigtramp-android` and `init.c`.
- Tasking: rendezvous, protected objects, `delay`, `abort`, task
  termination. Bionic has no `pthread_cancel`; the Android `s-osinte`
  handles that.
- 128-bit integers and `Long_Long_Float`, which maps to `Long_Float` through
  `a-nallfl__wraplf`.
- `GNAT.Sockets` (uses the `gsocket.h` Android branch).
- Check `readelf -l` on executables: PT_TLS alignment (bionic on arm64
  rejects under-aligned TLS segments) and 16 KB `LOAD` alignment.
- ACATS: add an `adb` runner to the testsuite (push the binary, run it, fetch
  the exit status), modelled on the WASI/node runner.

**Done when:** the ACATS pass rate on a device is close to native
`aarch64-linux-gnu`, with the remaining failures understood.

### Phase 4: Using Ada in an Android app (M)

Android apps have no Ada `main`: the Ada code is a **standalone encapsulated
shared library** (`libfoo.so`) with `libgnat_pic.a`/`libgnarl_pic.a`
linked in, so it depends only on bionic.

- **JNI example**: Kotlin/Java `System.loadLibrary("foo")`; `JNI_OnLoad`
  calls `fooinit` (the elaboration routine of the library). Ada exports
  `Java_<pkg>_<Class>_<method>` with `Convention => C`.
- **NativeActivity example**: no Java code;
  `android_native_app_glue` (C, from the NDK) calls into an Ada main loop.
- gprbuild project templates for both (library kind `relocatable`,
  `Library_Standalone use "encapsulated"`, linker flags
  `-Wl,-z,max-page-size=16384`, `-llog -landroid`).
- Gradle/CMake glue: drop the `.so` into `jniLibs/arm64-v8a/`, or use an
  `IMPORTED` library in CMake.
- **logcat output**: a small binding to `__android_log_write`, plus an
  option to send the last-chance handler output (and optionally
  `Ada.Text_IO` standard output) to logcat. Otherwise unhandled exceptions in
  an app are silent.

**Done when:** both examples build into APKs that install and run, and an
unhandled Ada exception shows up in `adb logcat`.

### Phase 5: More ABIs, CI and packaging (L)

- **x86_64-linux-android**: write a new `Makefile.rtl` section (local patch
  in `patches/`, candidate for upstreaming), modelled on the aarch64 one with
  the x86_64 Linux `s-parame`/`system` units. This is what makes **CI
  practical**: GitHub's x86_64 runners can run an x86_64 Android emulator
  with KVM, while arm64 images on x86 hosts are slow or unsupported.
- **armeabi-v7a**: already in `Makefile.rtl` with ARM EHABI. GNAT-LLVM's
  EHABI path is untested, so treat it as lower priority (Play doesn't require
  32-bit).
- CI workflow: build the runtimes, run the Phase 3 smoke tests and ACATS in
  the emulator.
- Release: ship `rts-android` runtimes in the release tarball and the Alire
  index, and document the setup in a `BUILD-ANDROID.md` modelled on
  `BUILD-WASM.md`.

## Test environment

Set up on the development host (WSL2 Debian 13, x86_64), all without root,
under `~/android/`:

- **NDK r30** (30.0.16248370, LTS, clang 21 based on r574158c) from
  <https://developer.android.com/ndk/downloads>: download
  `https://dl.google.com/android/repository/android-ndk-r30-linux.zip`,
  check its SHA-1 (`5107f898313790e449e87eee2183d9a20602dee9`, the only
  checksum the page publishes) and size (738633529 bytes), unzip it in
  `~/android`, and `ln -s android-ndk-r30 ~/android/ndk`. Its clang is LLVM
  21 based, the same major version as GNAT-LLVM's LLVM, but objects are
  still mixed as plain ELF only (no LTO across the two).
- **qemu-aarch64** in user mode: Debian 13's `qemu-user-static` is now a
  transitional package, and `qemu-user` ships static-pie binaries, so
  `apt-get download qemu-user && dpkg -x qemu-user_*.deb ~/android/qemu`
  is enough: `~/android/qemu/usr/bin/qemu-aarch64` (10.0.13).

The compiler was rebuilt with the Alire GNAT and gprbuild and the Debian
LLVM 21 (about 45 s; no `CLANG_LINK_LIB` or `LD_LIBRARY_PATH` needed):

    cd llvm-interface
    PATH=$HOME/.local/share/alire/toolchains/gnat_native_16.1.0_9f74f58a/bin:$HOME/.local/share/alire/toolchains/gprbuild_26.0.1_e3f27f25/bin:/usr/lib/llvm-21/bin:$PATH \
      make build

`make build` doesn't touch the runtimes; `make gnatlib` would rebuild
`rts-native`.

The quick test loop needs no device: a **static** executable runs under
`qemu-aarch64` directly, since it has no `/system/bin/linker64` to find.

    llvm-interface/android/smoke/run.sh             # aarch64, API 29
    llvm-interface/android/smoke/run.sh aarch64 x86_64 armv7a i686
    ANDROID_API=21 llvm-interface/android/smoke/run.sh   # emulated TLS
    ADB="/mnt/c/Android/platform-tools/adb.exe -s SERIAL" \
      llvm-interface/android/smoke/run.sh aarch64 x86_64 armv7a

For each architecture the script builds, checks the ELF headers, runs the
static executable on the host (`qemu-aarch64`/`qemu-arm` for the Arm ABIs,
directly for x86), and with `ADB` set, runs both executables on the device
if its `ro.product.cpu.abilist` has the ABI. Each check prints `PASS:`,
`FAIL:` or `SKIPPED:`, and a summary line follows. The exit status is 1 if
anything failed, and 2 (`NOTHING RAN`) if no executable could be run.
The options (environment variables) are described in the script itself.

The output for aarch64 includes:

    LOAD  ... R E 0x4000
    TLS   0x000f40 0x...8f40 0x...8f40 0x000004 0x000004 R   0x40
    0x...01 (NEEDED)   Shared library: [libdl.so]
    0x...01 (NEEDED)   Shared library: [libc.so]
    0x...6ffffffb (FLAGS_1)  NOW PIE
    smoke_sum = 36
    x18 preserved across Ada call: yes
    thread 0: counted 1000 (expected 1000)
    ...
    thread 3: counted 4000 (expected 4000)
    main thread counter = 100 (expected 100)
    android smoke: PASS

Notes:

- PIE (dynamic) executables need bionic's linker and libraries, so they
  only run on a device or emulator. Static executables are fine for tests,
  but apps always use dynamic linking. The static libc in the NDK is built
  for the newest API level (the binary is tagged "for Android 37").
- `PT_TLS` is 64-byte aligned on arm64 thanks to an empty 64-byte aligned
  `.tdata` in the NDK's `crtbegin_*.o`, and every `LOAD` segment is 16 KB
  aligned (NDK r28+ default). Shared libraries don't need the 64-byte
  alignment (`libsmoke.so` has 4), only executables.
- If the Ada code were compiled for `aarch64-linux-gnu` instead, the test
  reports `x18 preserved across Ada call: NO`, so the check is real.
- 32-bit bionic (armv7a, i686) aborts at the first `pthread_mutex` use
  when the host's `pid_max` is above 65535 (`32-bit pthread_mutex_t only
  supports pids <= 65535`), which is the case on WSL2 (4194304). The script
  then skips the host run; the 32-bit executables do run on the device.
  32-bit ABIs have 4 KB `LOAD` alignment and a 32-byte `PT_TLS` alignment
  (8 words), which is what the script checks there.
- **x86_64 static Android executables run natively** on the x86_64 Linux
  host (`run.sh x86_64` does that). So, once an x86_64 Android runtime exists
  (gap 7), much of Phase 3 can run on an x86_64 host or CI runner without an
  emulator; only dynamic executables and apps need one.
- **Device**: with the device plugged into Windows and USB debugging on,
  the Windows `adb.exe` (Android SDK platform-tools, here
  `/mnt/c/Android/platform-tools/adb.exe`) works from WSL. When the `ADB`
  command is a `.exe`, the script copies the executables to a Windows
  directory (`%TEMP%\gnat-llvm-smoke`, or `ADB_STAGE`) and pushes them from
  there with a `wslpath -w` path, then runs them in
  `/data/local/tmp/gnat-llvm-smoke`. `adb shell` returns the remote exit
  status, which the script checks.
- Device results (OnePlus 7T, Android 12, API 31): PASS for the PIE and
  static executables of `aarch64-linux-android29`, `…21`,
  `armv7a-linux-androideabi29` and `…21`; x86_64 is reported SKIPPED
  there.

## Risks and things to verify

- **The upstream Android runtime is maintained against GCC-built GNAT
  Pro**, not against GNAT-LLVM. Expect small fixes (as with wasm), carried
  in `patches/`.
- **TLS layout on arm64 bionic**: PT_TLS alignment requirements and
  emulated vs ELF TLS. Mitigated by API 29+ and the Phase 1 wrapper change;
  the NDK-linked smoke executables have a 64-byte aligned `PT_TLS`.
- **Signal-to-exception path**: depends on the CFI in
  `sigtramp-android-asm.h` being read correctly by the NDK's libunwind.
- **Link-time runtime libraries** (`libclang_rt.builtins`, `libunwind.a`)
  live in the NDK clang's resource directory; linking with system clang 21
  instead of the NDK clang would need explicit paths. Use the NDK clang.
- **gprconfig quirks** (`--config` not passing the runtime adalib to the
  binder, see `BUILD-WASM.md`) may affect cross builds the same way.

## Alternatives considered

### Stock GNAT (GCC) cross compiler

GCC supports `*-linux-android` targets, and the Ada runtime port above
works for it too. You'd build binutils plus a GCC 15/16 cross compiler with
`--target=aarch64-linux-android --with-sysroot=<NDK sysroot>
--enable-languages=c,ada`. The catch: Google dropped GCC from the NDK in r18
(2018), so building libgcc against the clang-oriented bionic headers is
unmaintained territory and may need fixes. That route is viable, but it
means owning a whole GCC cross toolchain, while GNAT-LLVM reuses the NDK as
is.

### AdaCore GNAT Pro

GNAT Pro has had an Android target since 7.2 (2014, 32-bit ARM, with AJIS
for Java interop). AdaCore's roadmap lists 64-bit Arm Android, and iOS
(device and simulator) is documented in the current cross-platform user's
guide supplement. Both are in the Assurance/Enterprise editions only.

## Open questions

- Is API 29 an acceptable minimum, or is emulated TLS (API 21+) needed?
- Should the API level be part of the runtime directory name, or be a
  link-time-only choice?
- Upstream the x86_64 Android `Makefile.rtl` section to GCC, or carry it
  locally?
- Should `Ada.Text_IO` standard output go to logcat by default in a separate
  "app" runtime variant, or only on request?

## References

- AdaCore, GNAT Pro 7.2 for Android:
  <https://www.adacore.com/press/gnat-pro-7-2-for-android>
- AdaCore, GNAT User's Guide Supplement for Cross Platforms, iOS Topics:
  <https://docs.adacore.com/gnat_ugx-docs/html/gnat_ugx/gnat_ugx/ios_topics.html>
- AdaCore roadmap:
  <https://docs.adacore.com/live/wave/roadmap/html/roadmap/index.html>
- GNATbench, Using AJIS for Android:
  <https://docs.adacore.com/gnatbench-docs/src/using_ajis_android/using_ajis_android.html>
- Ada forum, "Ada-based applications in Android?" (2023):
  <https://forum.ada-lang.io/t/ada-based-applications-in-android/406>
- comp.lang.ada, "Ada on Android and iOS?":
  <https://usenet.ada-lang.io/comp.lang.ada/ly8rce2baz.fsf@pushface.org/t/>
- Ada on Android (GNATDroid era):
  <https://rveenker.home.xs4all.nl/Ada%20on%20Android.html>
- `ids1024/ada-android` Docker image:
  <https://hub.docker.com/r/ids1024/ada-android>
- `gcc_termux` (GNAT packages for Termux):
  <https://www.github.com/its-pointless/gcc_termux>
- Android NDK native-activity sample:
  <https://developer.android.com/ndk/samples/sample_na>
- GCC sources: `gcc/ada/Makefile.rtl` (Android section),
  `gcc/ada/ChangeLog-2024` (2024-10-08, aarch64 Android `s-linux`).
