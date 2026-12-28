# Android Target: Investigation and Plan

Status: **Phases 1 to 4 done** for arm64-v8a (December 2026): `make android`
builds a full runtime, Ada programs using it, tasking and signal-raised
exceptions included, run on a device, all of ACATS has the same results
there as natively on x86_64, and Ada works in apps, called from Java or as a
NativeActivity. To use it in an app, see "Phase 4 status".
(As everywhere with GNAT-LLVM, an exception raised from a signal is only
caught by a handler in a calling subprogram: see "Phase 2 status".) See
"Phase 1 status" to "Phase 4 status" and "Test environment" below.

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
- What was missing was mostly **build glue in this repository** (done in
  Phases 2 and 3, with a few small runtime patches and code generation fixes),
  an on-device test loop (`android/run.sh`, and ACATS), and the
  **app-integration story** (`android/app/`). The TLS defaults (gap 6) are
  fixed.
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
  `llvm-gcc` then uses for linking. The NDK ships such wrappers
  (`aarch64-linux-android29-clang`). (Phase 2 found that neither part works
  as is for a cross target; see "Phase 2 status".)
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

Gaps 1 to 5 are closed by Phase 2; several turned out different from the
above, and Phase 2 found more (signal-raised exceptions, copy relocations,
the link helper): see "Phase 2 status". Gap 8 is closed by Phase 3, and
gap 9 by Phase 4.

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
| `uwtable` module flag | none | async (2) | left: same as on Linux, where the runtime and exceptions work. Signal-raised exceptions did fail at first, but for another reason (Phase 2 status); every function has an FDE |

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

#### Phase 2 status

Done for arm64-v8a. **The "done when" is met** on the OnePlus 7T (Android
12, API 31), with one change: `llvm-gnatmake` has no `--target` switch
(it says `invalid switch`), so the target goes after `-cargs` and `-largs`:

    cd llvm-interface
    export PATH=$HOME/.local/share/alire/toolchains/gnat_native_16.1.0_9f74f58a/bin:$HOME/.local/share/alire/toolchains/gprbuild_26.0.1_e3f27f25/bin:/usr/lib/llvm-21/bin:$PATH
    make android            # ANDROID_ABI=arm64-v8a ANDROID_API=29 ANDROID_NDK=~/android/ndk

    export PATH=$PWD/bin:$PATH
    RTS=$PWD/lib/gnat-llvm/aarch64-linux-android/rts-android
    llvm-gnatmake --RTS=$RTS hello.adb \
      -cargs --target=aarch64-linux-android29 \
      -largs --target=aarch64-linux-android29     # PIE
    #  ... -largs --target=aarch64-linux-android29 -static   static
    #  ... -R -bargs -shared -cargs ... -largs ...            shared runtime
    gprbuild --config=$RTS/android.cgpr -Phello              # PIE

`make android` runs `make build`, then a sub-make with the Android
target variables (about 2.5 minutes here). That sub-make never runs
`setup`, so the compiler's default triple stays the host's, and it only
writes under `lib/gnat-llvm/<triple>/rts-android` and
`libexec/gnat-llvm/<triple>`: `rts-native`, the wasm runtimes and the
`lib/rts-native` link are unchanged (same SHA-256 over every file before
and after). The result:

    lib/gnat-llvm/aarch64-linux-android/rts-android/
      target.atp  ada_source_path  ada_object_path
      android.cgpr                gprbuild configuration (see below)
      adainclude/                 1613 sources, copies
      include/
      adalib/  libgnat.a     libgnarl.a       static, for executables
               libgnat_pic.a libgnarl_pic.a   -fPIC, for shared libraries
               libgnat-16.so libgnarl-16.so   shared, with that soname
               libgnat.so -> libgnat-16.so, libgnarl.so -> libgnarl-16.so
    libexec/gnat-llvm/aarch64-linux-android/bin/
      llvm-helper -> <NDK>/toolchains/llvm/prebuilt/linux-x86_64/bin/clang
      ld.lld      -> <NDK>/.../bin/ld.lld

**API level: not in the directory name.** The runtime is compiled for
`ANDROID_API` (default 29), which is then the minimum API level of the
programs using it: below 29 the TLS model changes (emulated TLS, gap 6), and
the bionic headers hide what is newer than the API level. Programs compile
and link for that level or any higher one (`--target=aarch64-linux-android31`
works with the API 29 runtime, tested on the device). The triple directory
is the API-less `aarch64-linux-android`, the name gprconfig's `targetset.xml`
knows. A runtime for API 21 to 28 would be a separate one,
`make android ANDROID_API=21 ANDROID_RTSBASE=rts-android21` (not built or
tested).

How the gaps turned out:

1. **Cross build.** `target` and `llvm_target` were overridable already
   (from the make command line, as CI does), but they must not reach
   `setup`, whose `configure_default_target.sh` would make Android the
   compiler's default triple: hence the sub-make. `OSCONS_CC` is the NDK
   `clang --target=<triple>`, with `OSCONS_SWITCHES=-fno-integrated-as`:
   clang's integrated assembler rejects the `->CND:` text that
   `s-oscons-tmplt.c` puts in inline asm for `xoscons`, even with `-S`.
   The ARM `sigtramp-android.c` includes `<sigtramp-android-asm.h>`, so the
   C files also get `-I` of `adainclude`.
2. **`target_os`**: as planned. The Makefile now takes the OS of any
   `*-linux-android*` triple whole (`linux-android`, `linux-androideabi`),
   as GCC's configure does.
3. **`target.atp`**: as planned, `quicklib` passes `--target` and `--RTS`
   when `RTS_TRIPLE` is set. It also wrote `gnatllvm_target_info.o` and
   `.ali` into `llvm-interface/` instead of `obj-static`, and failed when
   `obj-static` didn't exist (static-pic builds): both fixed, the native
   `target.atp` is unchanged.
4. **Variants.** FSF gprbuild names the static-pic libraries `libgnat.a`,
   not `libgnat_pic.a` as the `automated` rule expects, and it can't give
   the runtime's shared libraries a soname (`libgnat.gpr` has no
   `Library_Version`), while gprlib links each with `-lgnat-<version>`.
   So the `android` rule builds static-pic with gprbuild, renames the
   archives, and links `libgnat-16.so` and `libgnarl-16.so` from them
   (`--whole-archive`, `-Wl,--no-undefined`), as GCC's
   `gnatlib-shared-dual` does. The `automated` rule is untouched.
5. **gprconfig**: as planned, it can't configure this: the `GNAT_LLVM`
   compiler description has no `*-linux-android` prefix, and `llvm-gcc
   -dumpmachine` gives the host. `make android` writes `android.cgpr` from
   `android/android.cgpr.in` (Ada: `llvm-gcc --target --RTS`; C: NDK clang;
   archiver: NDK `llvm-ar`/`llvm-ranlib`; link: `llvm-gcc --target`), used
   both to build the runtime and for programs. As feared in "Risks",
   gprbuild passes no `--RTS` with a `--config` (the native `libgnat.a`
   got linked), so the configuration adds it to the compiler and binder
   switches. It also maps the binder's `-static` (static GNAT runtime) to
   nothing: passed on, it made a static executable.

Found in Phase 2:

- **The link helper.** `llvm-gcc` only looked for `llvm-helper` in
  `libexec/gnat-llvm/<default triple>`, so a cross helper was never used.
  It now looks in the directory of the `--target` (or `-target`) triple,
  then of that triple without its trailing number (the API level), then of
  the default triple (`gcc_wrapper.adb`). The helper is the NDK's `clang`
  binary itself: the `<triple>-clang` wrappers are shell scripts running
  `` `dirname $0`/clang ``, which fails through a link. `llvm-gcc` passes
  the `--target`, and the clang finds its resource directory and sysroot
  from its real path, so the `$(LIBEXEC_DIR)` rule's copy of the NDK's
  `lib/` (826 MB) isn't needed.
- **Signal-raised exceptions** (null dereference) went wrong on the device:
  without tasking, `Storage_Error` was caught but the handler resumed in a
  corrupted frame (`Put_Line` printed a stretch of `.rodata`); with
  tasking, it went unhandled. The NDK's unwinder, LLVM's libunwind, steps
  through the kernel's signal frame and finds the right FDE for the
  interrupted frame (its lookup does handle signal frames), but it only
  applies the CFA rows that start strictly before the PC (`codeOffset <
  pcoffset` in `DwarfParser.hpp`), as fits a return address. When the
  faulting load is the first instruction after a CFA change (a leaf
  function's `sub sp, sp, #16`), its own row is ignored, so the CFA is off
  by 16. `init.c` already bumps the PC for Darwin arm64, also an LLVM
  libunwind platform. `patches/gcc-16-android-aarch64-signal-pc.patch` does
  the same in the Android section of `__gnat_adjust_context_for_raise`,
  which both the non-tasking (`init.c`) and the tasking
  (`s-intman__android.adb`) handlers call. It suits libgcc's unwinder too
  (the PC stays inside the faulting instruction, for the FDE and the
  call-site lookups), so it is an upstream candidate. A reviewer confirmed
  it on the device: undoing the bump at run time makes phase 2 of the
  unwinding fail again.
- **Signal-raised exceptions are only caught by a caller's handler.** For
  LLVM only calls raise, on every target, not just Android. This showed in
  two ways:
  - At `-O2` LLVM found that a function without calls can't raise
    (`nounwind`), and a call to it then got no handler, so the first `-O2`
    run of the tests had every signal-raised exception unhandled. Fixed:
    the inference is now off unless checks are suppressed with `-gnatp`
    (`-fnon-call-exceptions` in the main README), and so is argument
    promotion, which at `-O3` moved the faulting load to the caller, out of
    reach of its handler. The tests no longer need a `raise` that is never
    reached.
  - A handler in the same subprogram as the faulting instruction may not
    run, nor may one in a subprogram that the instruction was inlined into:
    it depends on the calls around it. This remains, so the tests keep
    their faulting function `Deref` out of line with `pragma No_Inline`,
    and handle the exception in its callers. It takes a suppressed check,
    or an invalid address, to get there: the front end's own check for null
    is a call, which has none of these problems.

  `testsuite/signal-exceptions` tests both, natively and on a device.
- **Copy relocations.** The first executable using the shared runtime was
  refused by bionic: `COPY relocations are not supported`. In PIE code,
  GNAT-LLVM marks the Ada variables of other units `dso_local` (direct
  access: `constraint_error`, `system__soft_links__*`, ...), which needs a
  copy relocation when they are in a shared library. Clang never does
  that: it uses the GOT for any PIC or PIE code, Android or not, and direct
  access only with `-fno-pic`. `Direct_Access_External_Data`
  (`gnatllvm-codegen`, only consulted for PIE) is now False for Android
  triples, and such variables go through the GOT there. It stays True
  elsewhere, which have copy relocations, so as not to change their code
  (a general rule like Clang's would be cleaner, but changes every native
  PIE object, and is left for a deliberate change with a testsuite run):
  the objects of 7 units
  (`a-textio`, `s-taprop`, `a-except`, `g-socket`, `a-calend`, `s-soflin`
  and `rts_check`) are byte-identical before and after for
  `x86_64-pc-linux-gnu`, `aarch64-linux-gnu` and `wasm32`, and only the
  `aarch64-linux-android29` ones change.
- **qemu-aarch64** (10.0) can't run signal-raised exceptions, with or
  without tasking: the handler faults again and again while unwinding
  (`qemu -strace` shows the same `SIGSEGV` repeated) and scudo runs out of
  memory. The cause is in qemu (Phase 3 status); the qemu runs leave the
  null dereferences out.
- **Run path.** gnatlink gives an executable linked with the shared
  runtime (`-bargs -shared`) a `RUNPATH` with this host's `adalib`; use
  `llvm-gnatmake -R` to leave it out. gprbuild added one to every
  executable (object and runtime directories), so `android.cgpr` has no
  `Run_Path_Option`. On the device, the libraries are found through
  `LD_LIBRARY_PATH` or, in an APK, the app's library directory; packaging
  is a Phase 5 item. That link also warns `argument unused during
  compilation: '-shared-libgcc'` (harmless).
- **`long double`**: `target.atp` has `Long_Double_Size 64` for
  `aarch64-linux-android29`, while C's `long double` is 128-bit IEEE there.
  GNAT-LLVM gives the same for `aarch64-linux-gnu` and
  `x86_64-linux-android29`; it only matters for `Interfaces.C.long_double`
  and C interfaces using `long double`. Left as is.
- **armeabi-v7a** (the stretch goal): `make android ANDROID_ABI=armeabi-v7a`
  builds the whole runtime (`lib/gnat-llvm/armv7a-linux-androideabi/`)
  once `patches/gcc-16-arm-clang-unwind-h.patch` stops `tracebak.c` from
  redefining `_URC_NORMAL_STOP`, which Clang's `unwind.h` has. On the
  device, `hello` (PIE, static, gprbuild) and the unhandled-exception run
  work, but **a handled exception isn't found**: an explicit `raise` in a
  block with a handler ends in the last-chance handler, and `rts_check`
  crashes (status 139) or hangs (shared runtime). Solved in Phase 3, see
  there.

Verified with `android/rts/run.sh` (see "Test environment"), device
attached, at `-O2` (the default) and `-O0` (`ADAFLAGS=-O0`), and with API
29 and API 31 (`ANDROID_API=31`): 25 passed, 0 failed, 2 skipped (the qemu
`segv` and `segv_notask` runs) each time. The checks:

| Executable | qemu-aarch64 | Device |
|------------|--------------|--------|
| `hello_pie` (gnatmake) | - | PASS |
| `hello_static` (gnatmake) | PASS | PASS |
| `hello_gpr` (gprbuild, PIE) | - | PASS |
| `rts_check_pie` | - | PASS: checks, unhandled, segv |
| `rts_check_static` | PASS: checks (`nosignal`), unhandled | PASS: checks, unhandled, segv |
| `rts_check_shared` (`libgnat-16.so`) | - | PASS: checks, unhandled, segv |
| `segv_notask_pie`, `_static` (no tasking) | - | PASS |

plus an ELF check of each: PIE with `/system/bin/linker64`, or static,
16 KB `LOAD` alignment, no `RUNPATH`, and for `rts_check_shared`,
`NEEDED` `libgnat-16.so` and `libgnarl-16.so`. `rts_check`
(`android/rts/rts_check.adb`) prints, on the device:

    ok:   handled explicit Constraint_Error (explicit raise)
    ok:   index check raises Constraint_Error (rts_check.adb:98 index check failed)
    ok:   re-raise through 6 frames (depth 6)
    ok:   null dereference raises Storage_Error (signal) (s-intman.adb:120 explicit raise)
    ok:   rendezvous with 3 tasks
    ok:   protected object updated by 3 tasks (total 3000)
    ok:   Constraint_Error raised and handled in each task
    ok:   null dereference in each task raises Storage_Error
    ok:   delay 0.2 and Ada.Calendar.Clock (elapsed 0.200303000)
    ok:   Ada.Calendar.Clock is a plausible date (2026-12-27 10:33:37 UTC)
    rts check: PASS (10 checks)

and `segv_notask` (`init.c`'s handler, on its alternate signal stack):

    dereferencing null
    caught Storage_Error: stack overflow or erroneous memory access
    done

and `rts_check unhandled` and `rts_check segv` exit with status 1 after

    raised PROGRAM_ERROR : unhandled on purpose
    raised STORAGE_ERROR : s-intman.adb:120 explicit raise

(the tasking runtime's handler, `s-intman__android.adb`, raises without a
message). `android/smoke/run.sh aarch64 armv7a` still passes (host and
device), and a native `hello` and `rts_check` still build and run with
`rts-native`.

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

#### Phase 3 status

Done for arm64-v8a, on the OnePlus 7T. **The "done when" is met**: no ACATS
test fails, and each of the 2578 has the outcome it has natively on x86_64
(there is no `aarch64-linux-gnu` run to compare with). armeabi-v7a, which was
left for Phase 5, now has the same results.

**ACATS** (`testsuite/gcc-acats/gcc_acats.py --target android`, see its
README), at `-O2`, with PIE executables and the static runtime:

| Target | PASS | NA | TENTATIVE | Other | Time |
|--------|------|----|-----------|-------|------|
| x86_64-linux, native | 2535 | 31 | 12 | 0 | |
| arm64-v8a, on the device | 2535 | 31 | 12 | 0 | 6 min 18 s |
| armeabi-v7a, on the device | 2535 | 31 | 12 | 0 | 13 min, on a busy host |

The times include the builds, 9 at a time. For armeabi-v7a, 64 of the tests
were run again after the last fix below, not the whole suite.

On arm64-v8a the output is the same too, but for dates and four tests:

- `cxah001` counts the environment variables, `cxaj001` prints the locale
  (country `ZZ` and language `und` on Android: `locales.c` asks `setlocale`,
  and bionic has no locales with a country and a language of the user).
- `cxg2001` and `cxg2011` say that `Long_Long_Float` has 15 digits, not 18.

`c94020a` may print a line more or less: it aborts a task that may or may not
have started.

**Runtime checks** (`android/checks/`): programs that check their own results
and are also built natively, as their output must be the same on both. All pass
on the device:

| Program | What it checks |
|---------|----------------|
| `os_check` | `GNAT.OS_Lib` (files, temporary files, spawn), `Ada.Directories`, command line, environment, Text, Direct, Sequential and Stream I/O |
| `time_check` | `Ada.Calendar` and its children in 4 time zones, `Ada.Real_Time`, timing events, execution time |
| `socket_check` | `GNAT.Sockets`: name lookup, TCP over IPv4 and IPv6, UDP, timeouts, selectors |
| `tasking_check` | entry calls of each kind, abort, transfer of control, termination handlers, priorities, interrupts, stack overflow in tasks (`-fstack-check`), a large stack, 500 tasks at a time and 2000 in turn, barriers |
| `final_check` | finalization at the end of the program: normal, with an unhandled exception, and with `OS_Exit` |
| `number_check` | `Long_Long_Float`, floating-point I/O, elementary functions, wide text and UTF-8 |
| `int128_check` | 128-bit integers and decimals (not on armeabi-v7a), big integers |

**ELF properties**: all 2578 ACATS executables have 16 KB aligned `LOAD`
segments and a 64-byte aligned `PT_TLS`. `android/rts/run.sh` now checks the
latter as well.

Found and fixed:

- **Time zones**: `Ada.Calendar` took every time as UTC, since `sysdep.c`
  undefines `__linux__` for Android, and then has no code for it. For the same
  reason, `Get_Immediate` on a terminal waited for the end of the line.
  `patches/gcc-16-android-sysdep.patch`.
- **`Ada.Execution_Time`** didn't link: it asks for `-lrt`, which bionic
  doesn't have (its functions are in libc).
  `patches/gcc-16-android-exetim-librt.patch`.
- **armeabi-v7a exceptions**, three causes. The runtime checks now pass there
  too, exceptions raised from signals included.
  - Clang's `unwind.h` doesn't define `__ARM_EABI_UNWINDER__`, as GCC's does,
    so `raise-gcc.c` had the personality routine of the other ABI, with other
    parameters. Defining it also took reading the type table as
    `R_ARM_TARGET2` has it (offsets of pointers, while LLVM says absolute
    addresses). `patches/gcc-16-arm-clang-raise-gcc.patch`.
  - The stop function of a forced unwind, used for unhandled exceptions, gets
    the exception class as a pointer from the NDK's libunwind, but
    `unwind.h` says a 64-bit integer. Same patch. LLVM's libunwind has had
    this since LLVM 14, and no forced unwinding for ARM before; only NDK r30
    was tested.
  - LLVM's fast instruction selector for ARM, the default at `-O0`, looks for
    the static link of a nested subprogram in the wrong register. The runtime
    has `a-except` at `-O0`, and crashed there. `Avoid_Broken_Fast_ISel`
    (`llvm_wrapper.cc`) turns that selector off for ARM targets. It is a bug
    to report to LLVM: `ARMFastISel::fastLowerArguments` doesn't check for
    `nest`.
- **armeabi-v7a floating-point I/O** didn't link unless the program used the
  math library: `Makefile.rtl` gave it the `System.Double_Real` for processors
  with a fused multiply-add, and ARMv7 needs `fmaf` for that.
  `patches/gcc-16-android-arm-dorepr.patch`.

Known differences and limits:

- `Long_Long_Float` is `Long_Float` (`a-nallfl__wraplf`).
- `select ... then abort` only interrupts a computation at an abort completion
  point, such as `delay 0.0`. That is GNAT's rule for every target with this
  exception model.
- With `-fstack-check`, GNAT-LLVM raises `Storage_Error` for an object of more
  than 2.5 MB on the stack, on every target.
- **qemu-aarch64 and `SIGSEGV`**: the fault is in the unwinder. The vDSO that
  qemu gives the program has the signal trampoline, but no unwind entry for
  it, and its `.eh_frame` doesn't end with a terminator. LLVM's libunwind looks
  for an entry past the end, and that is the fault that repeats. Nothing to fix
  here.

To run everything but ACATS (about 2.5 minutes), and then ACATS:

    export ADB="/mnt/c/Android/platform-tools/adb.exe -s SERIAL"
    llvm-interface/android/run.sh
    testsuite/gcc-acats/gcc_acats.py --target android

The scripts need 1.5 GB free on the device, use at most 300 MB of it, and
delete what they put there, also when they fail or are interrupted. Interrupted
by a signal, they may take a while, as the current step ends first.

A 32-bit static executable can run on a host with a large `pid_max`, in a PID
namespace where process numbers are small. That is a way to debug one with
`qemu-arm -g PORT` and the NDK's `lldb.sh`. Start it with an executable script
`q.sh`:

    #!/bin/bash
    #  pidmax is a file with 32768 in it
    exec unshare -Urmpf --mount-proc bash -c \
      'mount --bind "$PWD/pidmax" /proc/sys/kernel/pid_max && exec qemu-arm "$@"' x "$@"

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

#### Phase 4 status

Done, for arm64-v8a and armeabi-v7a, on the OnePlus 7T. **The "done when" is
met**: both APKs install and run, and `adb logcat` shows

    F GnatLLVM: unhandled Ada exception: raised PROGRAM_ERROR : unhandled on purpose

followed by Android's crash report, with that text as its abort message and a
backtrace that starts where the exception was raised. (On armeabi-v7a this
doesn't hold for an exception that gets to Java: see "Rules" below.)

`android/app/` has:

| Directory | Contents |
|-----------|----------|
| `lib/` | `gnat_android.gpr`, to be with'ed by the project of an app: `Android_App` starts the Ada runtime in an app's process, `Android_Log` writes to logcat |
| `jni/` | `org.example.gnatllvm.jni`: Java that calls Ada, with strings, arrays, tasks and exceptions, and a self-test. `ada/jni.ads` is a small JNI binding |
| `native/` | `org.example.gnatllvm.activity`: a NativeActivity without Java. Ada has the main loop, and draws a square where the screen is touched |
| `run.sh` | Builds both APKs with `aapt2`, `javac`, `d8`, `zipalign` and `apksigner`, and tests them on a device |

**Using it.** An app has one library with all its Ada code and the runtime, a
stand-alone one of the kind "encapsulated". `jni/adajni.gpr` and
`native/adanative.gpr` are the templates:

    gprbuild --config=$RTS/android.cgpr -Pjni/adajni.gpr \
      -XANDROID_ABI=arm64-v8a -XBUILD_DIR=/tmp/build

The result needs only `libc.so`, `libdl.so`, `liblog.so` (and
`libandroid.so`), has 16 KB aligned `LOAD` segments, and exports only what
`Library_Symbol_File` lists. Stripped, `libadajni.so` has 324 KB for
arm64-v8a. The APKs, with both ABIs, have 0.6 and 1.0 MB. The start in a JNI
library, all in Ada:

    procedure Elaborate
    with Import, Convention => C, External_Name => "adajniinit";

    function On_Load (VM, Reserved : System.Address) return JNI.Int is
    begin                                          --  exported as JNI_OnLoad
       Android_App.Initialize (Elaborate'Access);
       Android_Log.Log_Unhandled_Exceptions ("MyApp");
       Android_Log.Redirect_Standard_Output ("MyApp");    --  if wanted
       return JNI.Version_1_6;
    end On_Load;

With Android Studio, build the library as above, copy it (stripped) to
`app/src/main/jniLibs/<ABI>/`, and Gradle packages it. If C++ code of the
app links with it, export its symbols too and add this to `CMakeLists.txt`.
**Both are untested**:

    # build.gradle.kts, in android { defaultConfig { ... } }
    minSdk = 29
    ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a") }

    # CMakeLists.txt
    add_library(adajni SHARED IMPORTED)
    set_target_properties(adajni PROPERTIES IMPORTED_LOCATION
      ${CMAKE_SOURCE_DIR}/../jniLibs/${ANDROID_ABI}/libadajni.so)
    target_link_libraries(mycode adajni)

**Rules** for the Ada code of an app:

- **Elaborate explicitly**, from `JNI_OnLoad` or `android_main`, not with
  `Library_Auto_Init`. Automatic elaboration runs inside `dlopen`, which holds
  the dynamic linker's lock, and the unwinder needs that lock: a library-level
  task that raises an exception while it is activated, even if it handles it,
  waits for `dlopen`, which waits for the task (tested: it hangs). Library-level
  tasks work with explicit elaboration.
- **No finalization.** Android ends processes without notice. A process may
  have several activities in turn, and the library can only be elaborated once,
  so `<library>final` is not for the end of an activity. The libraries are
  linked with `-z nodelete`, as signal handlers point into them.
- **No exception may leave a native method.** Each one handles `others` and
  has `JNI.Throw` make a Java exception of it. Otherwise the process ends as
  above on arm64-v8a, and **hangs on armeabi-v7a**: ART's 32-bit JNI stub has no
  unwind directives, and LLVM's libunwind takes it for its own caller forever.
- **`android_main` must not end early**, as the user interface waits for its
  thread: after an exception, it goes on with the events until the activity is
  destroyed. A new activity may start before the last one has ended, so its
  state isn't in global variables.
- A signal-raised exception still needs its handler in a caller, as everywhere
  with GNAT-LLVM.

**Signals.** `Android_App.Initialize` exists for these:

- `SIGSEGV`, ART's own: libsigchain gives ART the first look, whoever installs
  a handler later. `NullPointerException` from compiled code and
  `StackOverflowError` keep working, on the main thread and others, with
  GNAT's handlers installed. ART waits for `SIGQUIT` and `SIGUSR1` in a thread
  of its own, and they stay blocked in all others, Ada tasks included.
- **Crash reports**: with plain elaboration, there are none any more for
  `SIGSEGV`, `SIGBUS`, `SIGFPE` and `SIGILL` (tested), not even in code that
  isn't Ada: GNAT handles these signals of every thread, and ends the process
  with its message on the lost standard error. `Initialize` puts a handler in
  front that gives GNAT the signals from the code of its own library, and all
  others to the handler from before, that is, to debuggerd. On arm64-v8a, a
  fault in a C function called by the library, such as `memcpy`, is Ada's as
  well; on armeabi-v7a bionic's `memcpy` has wrong unwind tables, and it is a
  crash.
- `SIGABRT`: the runtime used it to interrupt aborted tasks (`SIGADAABORT`),
  and without tasking raised `Program_Error` for it, so `abort`, which many
  system libraries call for fatal errors, gave no crash report either. The
  runtime now leaves it alone, in any program, and uses `SIGUSR2`, for which
  apps have no handler (`patches/gcc-16-android-abort-signal.patch`).
  `SIGUSR2` is then reserved in `Ada.Interrupts`, and `kill -USR2` has no effect
  on an Ada program with tasks.
- `Ada.Interrupts` handlers can be attached and detached in an app, but are of
  little use: they need all threads to block the signal, and Java's don't.

**Threads that Ada didn't create** (Java's, or `android_main`'s) are registered
with the runtime at their first call, and can use tasks, exceptions, protected
objects and the secondary stack. `Android_App` always brings in the tasking
runtime, since the one without is not safe with several threads. A registered
thread's data is not freed when it ends, unless it called
`Android_App.Release_Thread_At_Exit`.

**logcat.** `Android_Log` is a library and not a change of the runtime: the
same runtime also serves command-line programs, whose output belongs on the
terminal, only the app knows its tag, and all it needs has hooks
(`GNAT.Exception_Actions`, `Ada.Task_Termination`). It acts before the
last-chance handler, which finalizes the library first, and could wait there
for tasks. Tasks that end with an unhandled exception, silently in Ada, are
logged and the others go on. Standard output and error go through a pipe and a
task that reads it.

Found and fixed:

- **Tasks were not waited for in foreign threads.** A task declared in a
  subprogram that a Java thread called was still running when the subprogram
  returned, and used its variables after they were gone. This is a bug of
  GNAT on all targets (the native GCC 16 has it too): the runtime makes such
  a task depend on the environment task.
  `patches/gcc-16-foreign-thread-tasks.patch`, an upstream candidate, tested
  by `testsuite/foreign-threads/run.sh`. As a consequence, an Ada main program
  that ends no longer waits for such tasks of a thread that is still running.
- **armeabi-v7a: a signal in a function without a stack frame** aborted the
  process (`libunwind: during phase1 personality function said it would stop
  here`), as that function has the stack pointer of its caller, where the
  handler is. Fixed in `patches/gcc-16-arm-clang-raise-gcc.patch`.
- `android.cgpr` left `--target` out when it linked an encapsulated library,
  and the host's linker was used.

**Tests.** `android/app/run.sh` checks the libraries (needed libraries,
alignment, exported symbols), installs each APK for each ABI, reads the results
from the log, and uninstalls it, also when it fails:

    ADB="/mnt/c/Android/platform-tools/adb.exe -s SERIAL" \
      llvm-interface/android/app/run.sh

It checks, on the OnePlus 7T and for both ABIs, the self-test of `jni/` (45
checks for arm64-v8a and 43 for armeabi-v7a), the crash reports for an unhandled
exception, `abort` and a fault outside Ada, and three activities in turn in one
process, the second with an exception in its main loop. It takes about 2
minutes.

The self-test of `jni/` is an `Instrumentation`: it needs no screen, and Android
doesn't freeze its process, as it does with an app started behind a locked
screen. The NativeActivity needs the device unlocked, and is SKIPPED otherwise.
`android/run.sh` doesn't include this test, as it installs apps.

Known limits: an exception takes about 0.2 ms on arm64-v8a in an app (the
unwinder goes through all the libraries of the process, under a lock).

### Phase 5: More ABIs, CI and packaging (L)

- **x86_64-linux-android**: write a new `Makefile.rtl` section (local patch
  in `patches/`, candidate for upstreaming), modelled on the aarch64 one with
  the x86_64 Linux `s-parame`/`system` units. This is what makes **CI
  practical**: GitHub's x86_64 runners can run an x86_64 Android emulator
  with KVM, while arm64 images on x86 hosts are slow or unsupported.
- **armeabi-v7a**: already in `Makefile.rtl` with ARM EHABI. GNAT-LLVM's
  EHABI path is little tested, so treat it as lower priority (Play doesn't
  require 32-bit). Phase 3 status: exceptions work, and so do the runtime checks.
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

For the apps of Phase 4, also:

- **Temurin JDK 17** in `~/android/jdk17`, from Adoptium's Debian repository
  (`https://packages.adoptium.net/artifactory/deb`, SHA-256 in its `Packages`),
  unpacked with `dpkg -x`. Its `lib/security/cacerts` is a link to a file that
  another package makes, and `sdkmanager` can't connect without it: make it
  from the system's certificates with `keytool`, as `-storetype JKS`. The
  tarball from <https://adoptium.net> has it.
- **Android SDK** in `~/android/sdk`: command-line tools 19.0
  (`commandlinetools-linux-13114758_latest.zip`, SHA-1
  `5fdcc763663eefb86a5b8879697aa6088b041e70` in the repository's
  `repository2-3.xml`) in `cmdline-tools/latest`, and then
  `sdkmanager "build-tools;35.0.1" "platforms;android-35"`, which asks to
  accept the licence.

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

The full runtime (Phase 2) has its own test, which needs `make android`
first:

    llvm-interface/android/rts/run.sh                   # qemu only
    ADB="/mnt/c/Android/platform-tools/adb.exe -s SERIAL" \
      llvm-interface/android/rts/run.sh
    ANDROID_API=31 ADB=... llvm-interface/android/rts/run.sh
    ANDROID_ABI=armeabi-v7a ADB=... llvm-interface/android/rts/run.sh

It builds `hello.adb`, `rts_check.adb` and `segv_notask.adb` (all in
`android/rts/`) with `llvm-gnatmake -O2` as PIE and static executables,
`rts_check` also with the shared runtime, and `hello` with gprbuild and
`android.cgpr`; checks their ELF headers (PIE or static, `LOAD`
alignment, no run path, and `libgnat-16.so`/`libgnarl-16.so` needed by
the shared one); runs the static ones under qemu, and with `ADB` set, all
of them on the device (with the shared libraries pushed next to them and
`LD_LIBRARY_PATH`). `rts_check` runs three times: its checks, then
`unhandled` and `segv`, which must exit with status 1 and the last-chance
handler's message. Its signals go to the tasking runtime's handler
(`s-intman`), so `segv_notask`, without tasks, checks `init.c`'s handler
and its alternate signal stack: a null dereference caught in the caller,
then `done`. Under qemu `rts_check` runs as `rts_check nosignal`, without
the null dereferences, and the `segv` and `segv_notask` runs are SKIPPED.
With `ADB` set but no device answering, the run FAILs. Output, options and
exit status otherwise work as for the smoke test. It takes about 20
seconds.

The Phase 3 checks, `android/checks/run.sh`, need `make android` and the native
runtime, as they compare the two; `ANDROID_ABI=armeabi-v7a` works there too.
`android/run.sh` runs all the tests above and `testsuite/signal-exceptions`,
and needs `ADB`.

## Risks and things to verify

- **The upstream Android runtime is maintained against GCC-built GNAT
  Pro**, not against GNAT-LLVM. Expect small fixes (as with wasm), carried
  in `patches/`.
- **TLS layout on arm64 bionic**: PT_TLS alignment requirements and
  emulated vs ELF TLS. Mitigated by API 29+ and the Phase 1 wrapper change;
  the NDK-linked smoke executables have a 64-byte aligned `PT_TLS`.
- **Signal-to-exception path**: on aarch64 it relies on the unwinder
  stepping through the kernel's signal frame, and needed a PC adjustment for
  LLVM's libunwind (Phase 2 status). On 32-bit ARM it depends on the CFI in
  `sigtramp-android-asm.h` being read correctly by the NDK's libunwind, which
  it is (Phase 3 status).
- **Link-time runtime libraries** (`libclang_rt.builtins`, `libunwind.a`)
  live in the NDK clang's resource directory; linking with system clang 21
  instead of the NDK clang would need explicit paths. Use the NDK clang.
- **gprconfig quirks** (`--config` not passing the runtime adalib to the
  binder, see `BUILD-WASM.md`): confirmed, and worked around in
  `android.cgpr` (Phase 2 status).
- **GNAT-LLVM's use of copy relocations** in PIE code: fixed for Android
  only (Phase 2 status). Clang doesn't use them in any PIC or PIE code;
  doing the same everywhere would change native code.
- **TLS of another unit in PIE** (found in review, not changed): on Linux
  PIE, an external thread-local variable of another unit gets
  `external dso_local thread_local`, so local-exec TLS, which Clang never
  does for a declaration. It would break if the variable were in a shared
  library. Pre-existing and not Android-specific; to look at with the
  copy-relocation rule above.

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
- Settled in Phase 2: the API level is not part of the runtime directory
  name. The runtime is built for a minimum API level (29), and programs
  pick theirs, that one or higher, at compile and link time.
- Should `make android` also build an API 21 runtime (emulated TLS)?
- Upstream the x86_64 Android `Makefile.rtl` section to GCC, or carry it
  locally?
- Settled in Phase 4: `Ada.Text_IO` standard output goes to logcat only on
  request (`Android_Log`), not by default in a runtime for apps.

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
