// SPDX-License-Identifier: Apache-2.0

package org.example.gnatllvm.jni;

import android.app.Instrumentation;
import android.os.Bundle;
import android.os.Process;
import android.util.Log;
import java.util.Arrays;
import java.util.concurrent.Callable;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * Writes a PASS or FAIL line to the log for each check, and then a DONE line. With an argument, ends
 * the process in one of the ways of Ada.FAILURES instead:
 *
 * <pre>am instrument -w [-e fail unhandled] org.example.gnatllvm.jni/.SelfTest</pre>
 *
 * It needs no screen, and while it runs, Android doesn't freeze the process, as it does with an app
 * in the background.
 */
public class SelfTest extends Instrumentation {
    private static final String TAG = "GnatLLVM";

    private String failure;
    private int passed;
    private int failed;

    private static final class Node {
        int value;
    }

    private static Node nothing;
    private static int depth;

    private void expect(String what, Object wanted, Callable<Object> action) {
        Object got;
        try {
            got = action.call();
        } catch (Throwable e) {
            got = e.getClass().getSimpleName() + ": " + e.getMessage();
        }
        if (wanted.equals(got)) {
            passed++;
            Log.i(TAG, "PASS: " + what);
        } else {
            failed++;
            Log.e(TAG, "FAIL: " + what + ": got " + got + ", wanted " + wanted);
        }
    }

    /** Enough times for ART to compile it, and then it has no check for null. */
    private static Object nullPointers(int count) {
        int caught = 0;
        for (int i = 0; i < count; i++) {
            try {
                nothing.value = i;
            } catch (NullPointerException e) {
                caught++;
            }
        }
        return caught;
    }

    private static int recurse(int n) {
        depth = n;
        return recurse(n + 1) + 1;
    }

    private static Object stackOverflow() {
        for (int i = 0; i < 3; i++) {
            depth = 0;
            try {
                recurse(1);
                return "no error";
            } catch (StackOverflowError e) {
                if (depth < 100) {
                    return "only " + depth + " calls";
                }
            }
        }
        return "caught";
    }

    private static Object inThread(Callable<Object> action) throws Exception {
        Object[] result = new Object[1];
        Thread thread = new Thread(() -> {
            try {
                result[0] = action.call();
            } catch (Throwable e) {
                result[0] = e;
            }
        });
        thread.start();
        thread.join();
        return result[0];
    }

    private void runtimes(String where) {
        expect("NullPointerException, " + where, 50000, () -> nullPointers(50000));
        expect("StackOverflowError, " + where, "caught", SelfTest::stackOverflow);
        for (int i = 0; i < Ada.CHECKS.length; i++) {
            final int what = i;
            if (what == 1 && !"aarch64".equals(System.getProperty("os.arch"))) {
                continue; // only handled there, see Android_App
            }
            expect(Ada.CHECKS[i] + ", " + where, "ok", () -> Ada.check(what));
        }
    }

    @Override
    public void onCreate(Bundle arguments) {
        super.onCreate(arguments);
        failure = arguments.getString("fail");
        start();
    }

    /** In a thread of its own. */
    @Override
    public void onStart() {
        runOnMainSync(() -> {
            if (failure != null) {
                Ada.fail(Arrays.asList(Ada.FAILURES).indexOf(failure));
            }
            run();
        });
        finish(0, new Bundle());
    }

    private void run() {
        expect("strings", "Hello Zoë, from Ada", () -> Ada.greet("Zoë"));
        expect("strings, more than ASCII", "Hello a\0b € \uD83D\uDE00, from Ada",
                () -> Ada.greet("a\0b € \uD83D\uDE00"));
        char[] many = new char[60000];
        Arrays.fill(many, 'x');
        expect("long string", 60000 + "Hello , from Ada".length(),
                () -> Ada.greet(new String(many)).length());
        expect("string too long", "RuntimeException: CONSTRAINT_ERROR: string too long for JNI",
                () -> Ada.greet(new String(new char[1000000])));
        expect("null string", "RuntimeException: CONSTRAINT_ERROR: null reference from Java",
                () -> Ada.greet(null));
        expect("arrays", "[-7, 0, 3, 3, 12]",
                () -> Arrays.toString(Ada.sort(new int[] {3, 12, -7, 3, 0})));
        expect("empty array", "[]", () -> Arrays.toString(Ada.sort(new int[0])));
        expect("tasks", 5050, () -> {
            int[] values = new int[100];
            for (int i = 0; i < values.length; i++) {
                values[i] = i + 1;
            }
            return Ada.sumWithTasks(values);
        });
        expect("exception handled in Ada", 0, () -> Ada.divideOrZero(1, 0));
        expect("exception thrown to Java", "ArithmeticException: from Ada",
                () -> Ada.divide(1, 0));
        expect("no exception", 6, () -> Ada.divide(42, 7));

        runtimes("main thread");
        expect("Java thread", "done", () -> inThread(() -> {
            runtimes("Java thread");
            return "done";
        }));

        expect("8 Java threads at a time", 8, () -> {
            AtomicInteger good = new AtomicInteger();
            Thread[] threads = new Thread[8];
            for (int i = 0; i < threads.length; i++) {
                threads[i] = new Thread(() -> {
                    boolean ok = true;
                    for (int j = 0; j < 4; j++) {
                        ok &= Ada.check(0).equals("ok") && Ada.check(3).equals("ok")
                                && Ada.sumWithTasks(new int[] {1, 2, 3}) == 6
                                && nullPointers(100).equals(100);
                    }
                    if (ok) {
                        good.incrementAndGet();
                    }
                });
                threads[i].start();
            }
            for (Thread thread : threads) {
                thread.join();
            }
            return good.get();
        });
        expect("300 Java threads in turn are forgotten", true, () -> {
            int before = Ada.threadCount();
            for (int i = 0; i < 300; i++) {
                inThread(() -> Ada.check(6));
            }
            Thread.sleep(100); // join doesn't wait for the native end of the last
            int after = Ada.threadCount();
            return after <= before ? true : before + " became " + after;
        });

        // ART collects garbage on SIGUSR1
        expect("SIGUSR1 is ART's", "ok", () -> {
            Process.sendSignal(Process.myPid(), Process.SIGNAL_USR1);
            Thread.sleep(200);
            return Ada.check(0);
        });
        Log.i(TAG, "DONE: " + passed + " passed, " + failed + " failed");
    }
}
