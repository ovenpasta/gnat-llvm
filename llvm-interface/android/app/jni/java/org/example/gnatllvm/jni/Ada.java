// SPDX-License-Identifier: Apache-2.0

package org.example.gnatllvm.jni;

/** The native methods, written in Ada: see ada/native_methods.ads. */
final class Ada {
    static {
        System.loadLibrary("adajni");
    }

    private Ada() {}

    static native String greet(String name);
    static native int[] sort(int[] values);
    static native int sumWithTasks(int[] values);
    static native int divideOrZero(int left, int right);
    static native int divide(int left, int right);

    // For SelfTest

    /** The order is that of Checks.Kind in ada/checks.ads. */
    static final String[] CHECKS = {
        "null dereference in Ada raises Storage_Error",
        "null dereference in memcpy called by Ada raises Storage_Error",
        "stack overflow in Ada raises Storage_Error",
        "200 Ada exceptions with a message",
        "a task ends with an unhandled exception, the others go on",
        "abort of a task in a delay and of one in an entry call",
        "rendezvous with a task of the library level",
        "task with a terminate alternative",
        "two tasks with a terminate alternative",
        "library-level task created by a local task",
        "attach and detach an interrupt handler",
        "ART's signals stay blocked, SIGSEGV is not",
        "Ada.Text_IO"};

    static native String check(int what);
    static native int threadCount();

    /** The order is that of Checks.Failure in ada/checks.ads. */
    static final String[] FAILURES = {"unhandled", "thread", "abort", "fault"};

    static native void fail(int how);
}
