Exceptions raised by a signal
=============================

`run.sh` checks that an exception that the runtime raises from a signal handler
(`SIGSEGV`, `SIGFPE`) gets to its Ada handler, with and without optimization.
It needs a built `llvm-interface` and its native runtime:

    ./run.sh

On an arm64 Android device, with the runtime of `make android`, or for another
ABI with `ANDROID_ABI`. For x86_64, it runs on an x86_64 Linux host if `ADB` is
not set:

    ADB="adb -s SERIAL" ./run.sh android
    ANDROID_ABI=x86_64 ./run.sh android

The host GNAT, as a control. Its `stack overflow` check fails when optimizing,
since GCC decides that a function that only calls itself can't raise:

    ./run.sh gcc

- `sig_notask.adb` and `sig_task.adb` run the checks of `checks.adb` without and
  with tasks, as the runtime has a signal handler for each.
- `limit_same.adb` and `limit_inlined.adb` are for what doesn't work: a handler
  in the same subprogram as the instruction that gets the signal, or in one that
  it was inlined into. They count as `XFAIL`, or `XPASS` if the exception is
  handled, neither of which is a failure.

Making those two work takes call-site table entries for the instructions that
may get a signal, while LLVM only makes them for an `invoke`. Two ways that look
simpler don't work:

- Empty `invoke`s on both sides of the instruction, whose entries LLVM merges
  into one that covers it. The register allocator doesn't know that control may
  leave between them, so the handler could find wrong values in registers.
- An `invoke` that reads the address first. The second access is wrong for
  memory-mapped devices, and the cost is that of the check that the program
  suppressed.
