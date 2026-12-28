#  Run a batch of tests on an Android device, for gcc_acats.py --target
#  android, which pushes this script and the batch, and runs it there with
#  the device's own shell and tools (toybox).
#
#  Usage: sh BATCH_DIR/run_android.sh BATCH_DIR TIMEOUT JOBS
#  With its whole path, by which gcc_acats.py finds the processes to stop.
#
#  In BATCH_DIR:
#    bin/PROGRAM   the executables
#    groups        the tests to run, one group a line: TEST=PROGRAM, more of
#                  them separated by commas. The tests of a group share a
#                  directory, and run in order
#    alone         the same, for tests to run with nothing else running
#    out/          made here: TEST.out, and TEST.status with the exit status
#                  and the time it took, in seconds
#  and at the end, results.tar.gz with out/.
#
#  Prints "ran TEST" after each test, which shows that the device is alive,
#  and "batch done" at the end.

if [ "$1" = -group ]; then
  #  Started by xargs, below: run_android.sh -group GROUP
  IFS=,
  set -- $2
  unset IFS
  run=$BATCH/run/${1%%=*}
  mkdir -p "$run/cwd" "$run/tmp" && cd "$run/cwd" || exit 1
  export TMPDIR=$run/tmp
  for test in "$@"; do
    name=${test%%=*}
    start=$SECONDS
    timeout -k 5 "$LIMIT" "$BATCH/bin/${test#*=}" \
      > "$BATCH/out/$name.out" 2>&1 < /dev/null
    status=$?
    echo "$status $((SECONDS - start))" > "$BATCH/out/$name.status"
    echo "ran $name"
  done
  cd "$BATCH" && rm -rf "$run"
  exit 0
fi

export BATCH=$1 LIMIT=$2
jobs=$3
cd "$BATCH" && mkdir -p out run || exit 1

#  As run_acats.sh does: 16 MB of stack, for the stack checking tests
ulimit -s 16384 || exit 1

#  No file over 16 MB (in blocks of 512 bytes), not to fill the device if a
#  test goes wrong
ulimit -f 32768 || exit 1

xargs -P "$jobs" -n 1 sh "$0" -group < groups
xargs -n 1 sh "$0" -group < alone

tar -czf results.tar.gz out && echo "batch done"
