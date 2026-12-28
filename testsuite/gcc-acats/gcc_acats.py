#!/usr/bin/env python3
"""Run the ACATS 4 suite shipped with GCC against GNAT LLVM.

The suite is taken from llvm-interface/gcc (gcc/testsuite/ada/acats-4), the
GCC checkout GNAT LLVM is built from.  This does the job of that directory's
run_all.sh, which only works from a GCC build tree, and adds parallelism, and
WebAssembly and Android targets.

Targets:
  native  llvm-gnatmake, native runtime
  wasi    llvm-gnatmake for wasm32-wasip1, run under node:wasi
  emcc    llvm-gnatmake for wasm32 with an Emscripten runtime, linked by
          emcc and run under node
  android llvm-gnatmake for Android, run on a device through adb, a batch of
          tests at a time, or for x86_64 on this host with --on-host
  gcc     the GNAT (GCC) found in PATH.  This is the control: what fails
          here is the fault of the test or of this script, not of GNAT LLVM

See README for usage.
"""

import argparse
import collections
import concurrent.futures
import os
import re
import resource
import selectors
import shutil
import signal
import subprocess
import sys
import tarfile
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
SUITE = ROOT / "llvm-interface/gcc/gcc/testsuite/ada/acats-4"

# Tests that read a file left behind by another test: both must run in the
# same directory, in this order.
FOLLOWS = {"ce2108f": "ce2108e", "ce2108h": "ce2108g", "ce3112d": "ce3112c"}

# C objects some tests import from
C_OBJECTS = {
    "cxb3004": ["cxb30040"],
    "cxb3006": ["cxb30060"],
    "cxb3013": ["cxb30130", "cxb30131"],
    "cxb3017": ["cxb30170"],
    "cxb3018": ["cxb30180"],
    "cxb3023": ["cxb30230"],
    "cxb3024": ["cxb30240"],
}

# Tests that must end with an unhandled exception, which the output shows
MUST_RAISE = {"eb4011a", "eb4012a", "eb4014a"}

# Units that gnatchop extracts but that are superseded within the same test
REMOVE = {
    "ca1020e": ["ca1020e_func1.adb", "ca1020e_func2.adb",
                "ca1020e_proc1.adb", "ca1020e_proc2.adb"],
    "ca14028": ["ca14028_func2.ads", "ca14028_func3.ads",
                "ca14028_proc1.ads", "ca14028_proc3.ads"],
}

# What the compiler says about features a configurable runtime leaves out
NOT_IN_RUNTIME = re.compile(
    r'error: (violation of restriction "'
    r'|construct not allowed in configurable run-time mode'
    r'|".*" is not a predefined library unit)')

# The ABIs, by architecture of the runtime's target
ANDROID_ABIS = {"aarch64": "arm64-v8a", "armv7a": "armeabi-v7a",
                "x86_64": "x86_64"}

# Tests that measure time, which run with nothing else running on the device
RUN_ALONE = {"c394001"}

# Tests that fail now and then on a busy host, with GCC's GNAT too: c394001
# expects an aborted task to be terminated within a millisecond. Such a failure
# only counts if it happens this many times in a row.
FLAKY = {"c394001"}
FLAKY_TRIES = 5

SOURCE_SUFFIXES = (".a", ".ada", ".adt", ".am", ".dep")

# Outcomes, and whether they count as a success
GOOD = ("PASS", "NA", "TENTATIVE")
OUTCOMES = {
    "PASS": "passed",
    "NA": "not applicable",
    "TENTATIVE": "tentatively passed",
    "UNSUPPORTED": "needs something the runtime leaves out",
    "FAIL": "ran and reported a failure",
    "NORESULT": "ran but did not report a result",
    "BADEXIT": "reported success, but did not end as required",
    "TIMEOUT": "did not finish in time",
    "BUILD": "did not build",
    "CRASH": "compiler crash",
}


#  stripped is a copy of exe without debug information, for the device
Program = collections.namedtuple("Program", "chapter name exe log stripped",
                                 defaults=[None])


def stack_limit():
    """As run_acats.sh does: 16 MB of stack, for the stack checking tests."""
    _, hard = resource.getrlimit(resource.RLIMIT_STACK)
    want = 16384 * 1024
    if hard != resource.RLIM_INFINITY:
        want = min(want, hard)
    resource.setrlimit(resource.RLIMIT_STACK, (want, hard))


def run(cmd, cwd, log, timeout, env=None):
    """Run cmd, append it and its output to log; return (status, output).

    The status is None if it timed out; its whole process group is killed.
    """
    cmd = [str(c) for c in cmd]
    proc = subprocess.Popen(
        cmd, cwd=cwd, env=env, stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        start_new_session=True, preexec_fn=stack_limit)
    try:
        out, _ = proc.communicate(timeout=timeout)
        status = proc.returncode
    except subprocess.TimeoutExpired:
        os.killpg(proc.pid, signal.SIGKILL)
        out, _ = proc.communicate()
        status = None
    out = out.decode("latin-1")
    with open(log, "a", encoding="latin-1") as f:
        f.write(f"$ {' '.join(cmd)}\n{out}")
        f.write("[timeout]\n" if status is None else f"[exit {status}]\n")
    return status, out


class DeviceError(Exception):
    """The device, or the connection to it, doesn't work."""


class Device:
    """An Android device, that runs programs in batches.

    A batch goes to the device as one archive, and its results come back as
    another: adb takes too long to start to do that for each program.  The
    device only has one batch at a time, in a directory that nothing else
    uses, and that is deleted at the end.
    """

    BATCH_TESTS = 120
    #  The size of the stripped programs of a batch.  The device briefly holds
    #  the compressed archive too, and then what the tests write
    BATCH_BYTES = 120 * 1024 * 1024
    #  Don't use a device with less free space than this
    MIN_FREE = 1536 * 1024 * 1024

    #  adb may fail when the host is busy (under WSL), and the device may
    #  disconnect for a moment: how many times to try, and for how long to
    #  wait for the device in between
    ATTEMPTS = 4
    RECONNECT = 60

    def __init__(self, args):
        self.adb = args.adb.split()
        self.dir = args.device_dir.rstrip("/")
        if not re.fullmatch(r"/data/local/tmp/\w[\w.-]*", self.dir):
            sys.exit(f"error: --device-dir {self.dir}: it is deleted, so it "
                     "must be a directory in /data/local/tmp")
        self.jobs = args.device_jobs
        self.timeout = args.timeout
        self.work = args.work.resolve() / "device"
        self.count = 0
        self.stopped = False

    def local(self, path):
        """The name of a local file for adb: adb.exe needs a Windows path."""
        if self.adb[0].endswith(".exe"):
            return subprocess.run(["wslpath", "-w", str(path)], check=True,
                                  stdout=subprocess.PIPE,
                                  text=True).stdout.strip()
        return str(path)

    def attempt(self, args, limit):
        """Run adb; return (status, output), the status being None if there
        is no output for limit seconds."""
        if self.stopped:
            raise DeviceError("interrupted")
        proc = subprocess.Popen([*self.adb, *args], stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT)
        out = b""
        with selectors.DefaultSelector() as selector:
            selector.register(proc.stdout, selectors.EVENT_READ)
            last = time.monotonic()
            while True:
                if not selector.select(1):
                    if not self.stopped and time.monotonic() - last < limit:
                        continue
                    proc.kill()
                    proc.wait()
                    return None, out.decode("latin-1")
                data = os.read(proc.stdout.fileno(), 65536)
                if not data:
                    break
                out += data
                last = time.monotonic()
        proc.stdout.close()
        return proc.wait(), out.decode("latin-1").replace("\r", "")

    def retry(self, what, action):
        """Call action until it returns (True, result); return the result."""
        for left in reversed(range(self.ATTEMPTS)):
            done, result = action()
            if done:
                return result
            if self.stopped:
                raise DeviceError("interrupted")
            result = re.sub(r"^ran .*\n", "", result, flags=re.M)
            print(f"{what} failed{', trying again' if left else ''}: "
                  f"{result.strip()[-300:] or 'no answer'}",
                  file=sys.stderr, flush=True)
            if left:
                time.sleep(2)
                self.attempt(["wait-for-device"], self.RECONNECT)
        raise DeviceError(f"{what} failed {self.ATTEMPTS} times: device "
                          f"lost? ({' '.join(self.adb)})")

    def adb_run(self, what, args, limit=60):
        """Run an adb command that can be repeated, and return its output."""
        def action():
            status, out = self.attempt(args, limit)
            return status == 0, out
        return self.retry(what, action)

    def clean(self):
        """The command that deletes all we have on the device, and stops what
        may still run there from an attempt that lost its connection."""
        #  The brackets keep pgrep from matching the shell that runs this.
        #  Not pkill: toybox's also kills that shell
        return (f"pids=$(pgrep -f '[/]{self.dir[1:]}/'); "
                f"[ -z \"$pids\" ] || kill -KILL $pids; "
                f"rm -rf '{self.dir}'")

    def check_space(self):
        #  Of the directory above ours, which may not exist now
        parent = self.dir.rpartition("/")[0]
        out = self.adb_run("reading the free space", [
            "shell", f"df -k {parent}"])
        free = int(out.strip().split("\n")[-1].split()[3]) * 1024
        if free < self.MIN_FREE:
            raise DeviceError(
                f"only {free >> 20} MB free on the device, and this needs "
                f"{self.MIN_FREE >> 20} MB")

    def prepare(self, abi, api):
        """Check that the device can run the programs, and clean it."""
        out = self.adb_run("reading the properties of the device", [
            "shell", "getprop ro.product.cpu.abilist && "
            "getprop ro.build.version.sdk && getprop ro.product.model"])
        abis, sdk, model = out.strip().split("\n")[-3:]
        if abi not in abis.split(","):
            raise DeviceError(f"the device runs {abis}, not {abi}")
        if int(sdk) < api:
            raise DeviceError(f"the device has API level {sdk}, and the "
                              f"programs need {api}")
        print(f"Device: {model}, API level {sdk}", flush=True)
        self.adb_run("cleaning the device", ["shell", self.clean()])
        self.work.mkdir()

    def finish(self):
        self.stopped = False
        for _ in range(self.ATTEMPTS):
            status, _ = self.attempt(["shell", self.clean()], 60)
            if status == 0:
                return
            time.sleep(2)
        print(f"warning: could not delete {self.dir} on the device",
              file=sys.stderr)

    def run(self, groups):
        """Run groups of programs, those of a group in order and in the same
        directory; return {name: (status, output)}, where the status is None
        for a program that timed out."""
        self.count += 1
        batch = self.work / str(self.count)
        batch.mkdir()
        archive, results = batch / "batch.tar.gz", batch / "results.tar.gz"
        lists = {"groups": "", "alone": ""}
        with tarfile.open(archive, "w:gz", compresslevel=1) as tar:
            tar.add(HERE / "run_android.sh", "run_android.sh")
            for group in groups:
                alone = any(p.name in RUN_ALONE for p in group)
                lists["alone" if alone else "groups"] += ",".join(
                    f"{p.name}={p.exe.name}" for p in group) + "\n"
                for p in group:
                    tar.add(p.stripped, f"bin/{p.exe.name}")
            for name, text in lists.items():
                (batch / name).write_text(text)
                tar.add(batch / name, name)

        self.check_space()

        #  If anything goes wrong, start again from a clean directory.  A
        #  program that hangs prints nothing until it times out.
        script = (f"cd {self.dir} && tar -xzf batch.tar.gz && "
                  f"rm batch.tar.gz && sh {self.dir}/run_android.sh {self.dir} "
                  f"{self.timeout} {self.jobs}")
        steps = [
            (["shell", f"{self.clean()}; mkdir -p {self.dir}"], 60),
            (["push", self.local(archive), f"{self.dir}/batch.tar.gz"], 300),
            (["shell", script], self.timeout + 120),
            (["pull", f"{self.dir}/results.tar.gz", self.local(batch)], 120)]

        def action():
            results.unlink(missing_ok=True)
            for args, limit in steps:
                status, out = self.attempt(args, limit)
                if status != 0:
                    return False, out
            try:
                return True, self.read(results, groups)
            except (OSError, EOFError, KeyError, ValueError,
                    tarfile.TarError) as error:
                return False, f"bad results: {error!r}"

        outcome = self.retry(f"batch {self.count}", action)
        self.adb_run("cleaning the device", ["shell", self.clean()])
        shutil.rmtree(batch)
        return outcome

    def read(self, results, groups):
        """The results of all the programs of groups, or an exception."""
        outcome = {}
        with tarfile.open(results, "r:gz") as tar:
            for name in [p.name for g in groups for p in g]:
                out = tar.extractfile(f"out/{name}.out").read()
                status, seconds = map(int, tar.extractfile(
                    f"out/{name}.status").read().split())
                #  timeout's own statuses, for SIGTERM and for SIGKILL
                if status in (124, 137) and seconds >= self.timeout:
                    status = None
                outcome[name] = status, out.decode("latin-1")
        return outcome


class Toolchain:
    def __init__(self, args):
        self.target = args.target
        self.opt = args.opt
        self.compile_args = [f"-{args.opt}", "-gnatws",
                             *(["-g"] if args.debug else [])]
        self.link_args = []
        self.make_args = []
        self.runner = []
        self.exe = ""
        self.builtins = None
        self.env = None

        if args.target == "gcc":
            self.prefix = ""
        else:
            self.prefix = str(args.bindir.resolve()) + "/llvm-"

        if args.target in ("wasi", "emcc"):
            needed = [("--rts", args.rts)]
            if args.target == "wasi":
                needed.append(("--sysroot", args.sysroot))
            for what, value in needed:
                if not value or not Path(value).is_dir():
                    sys.exit(f"error: target {args.target} needs {what} "
                             "DIRECTORY")
            #  The compiler takes the exception encoding from the environment,
            #  and it must match the one the runtime was built with
            exnref = Path(args.rts).name.endswith("-exnref")
            self.env = dict(os.environ,
                            GNAT_WASM_EH="exnref" if exnref else "legacy")
            self.make_args = [f"--RTS={Path(args.rts).resolve()}"]

        if args.target == "emcc":
            if not args.emcc or not shutil.which(args.emcc):
                sys.exit("error: target emcc needs --emcc or $EMCC")
            triple = "--target=wasm32"
            self.cc_args = [triple]
            self.compile_args.append(triple)
            #  gnatlink compiles the binder file and links with the same
            #  driver: emcc_link.sh hands the compilation to llvm-gcc and the
            #  link to emcc.
            self.link_args = [f"--GCC={HERE / 'emcc_link.sh'}"]
            self.env.update(
                EMCC=str(Path(shutil.which(args.emcc)).resolve()),
                LLVM_GCC=self.tool("gcc"),
                EMCC_COMPILE_FLAGS=" ".join([triple, *self.make_args]),
                EMCC_LINK_FLAGS=" ".join(
                    ["-fwasm-exceptions", "-sALLOW_MEMORY_GROWTH=1",
                     "-sSTACK_SIZE=16777216", "-sNODERAWFS=1",
                     "-sEXIT_RUNTIME=1"]
                    + (["-sWASM_LEGACY_EXCEPTIONS=0"] if exnref else [])),
                #  Outside the work directory, which is erased on each run
                EM_CACHE=str(args.work.resolve().parent / "em-cache"))
            self.runner = ["node"]
            self.exe = ".js"

        elif args.target == "wasi":
            triple = "--target=wasm32-wasip1"
            sysroot = f"--sysroot={Path(args.sysroot).resolve()}"
            self.cc_args = [triple, sysroot]
            self.compile_args.append(triple)
            self.link_args = [triple, sysroot,
                              "-Wl,-z,stack-size=16777216"]
            if args.builtins:
                #  clang only looks for its own copy.  Make it look in the
                #  work directory (see Suite.prepare) rather than name the
                #  library here: -lc must remain the last thing linked, as
                #  libgnat replaces some of its functions.
                self.builtins = Path(args.builtins).resolve()
                self.link_args.append(
                    f"-resource-dir={args.work.resolve() / 'clang'}")
            self.runner = ["node", "--no-warnings", HERE / "run_wasi.mjs"]
            self.exe = ".wasm"
        elif args.target == "android":
            #  The runtime is in the directory of its target
            rts = Path(args.rts or ROOT / "llvm-interface/lib/gnat-llvm"
                       "/aarch64-linux-android/rts-android").resolve()
            if not (rts / "adalib/libgnarl.a").exists():
                sys.exit(f"error: no Android runtime in {rts}")
            arch = rts.parent.name.split("-")[0]
            if arch not in ANDROID_ABIS:
                sys.exit(f"error: {rts} is for an unknown target")
            self.abi = ANDROID_ABIS[arch]
            self.api = args.api
            triple = f"--target={rts.parent.name}{args.api}"
            self.cc_args = [triple]
            self.compile_args.append(triple)
            self.link_args = [triple]
            if args.on_host:
                if self.abi != "x86_64":
                    sys.exit(f"error: --on-host is for x86_64, not {self.abi}")
                self.link_args.append("-static")
            #  The NDK's
            tools = args.bindir.resolve().parent / "libexec/gnat-llvm" \
                / rts.parent.name / "bin"
            self.clang = tools / "llvm-helper"
            self.strip = tools / "llvm-strip"
            if not self.strip.exists():
                sys.exit(f"error: no {self.strip}")
            self.make_args = [f"--RTS={rts}"]
        else:
            self.cc_args = []
            if args.rts:
                self.make_args = [f"--RTS={Path(args.rts).resolve()}"]

    def tool(self, name):
        return self.prefix + name

    def cc(self, source):
        if self.target == "emcc":
            exnref = self.env["GNAT_WASM_EH"] == "exnref"
            return [self.env["EMCC"], "-c", "-" + self.opt, "-fwasm-exceptions",
                    *(["-sWASM_LEGACY_EXCEPTIONS=0"] if exnref else []),
                    source]
        #  For Android, the clang that knows the NDK's headers
        compiler = self.clang if self.target == "android" else self.tool("gcc")
        return [compiler, "-c", "-" + self.opt, *self.cc_args, source]

    def make(self, main, output=None, flags=(), objects=()):
        """gnatmake command; only compiles if there is no output."""
        cmd = [self.tool("gnatmake"), *self.make_args, *flags]
        cmd += ["-c", main] if output is None else [main, "-o", output]
        cmd += ["-cargs", *self.compile_args]
        if output is not None and (self.link_args or objects):
            cmd += ["-largs", *objects, *self.link_args]
        return cmd


def read_list(name):
    lines = (SUITE / name).read_text().split("\n")
    return {s.strip() for s in lines if s.strip() and not s.startswith("#")}


class Suite:
    def __init__(self, args, tools, device=None):
        self.tools = tools
        self.device = device
        self.timeout = args.timeout
        self.keep = args.keep
        self.work = args.work.resolve()
        self.support = self.work / "support"
        self.tests = self.work / "tests"
        self.log = self.work / "support.log"
        self.dynamic_elab = read_list("elabd.lst")
        self.stack_check = read_list("stackcheck.lst")
        self.float_store = read_list("floatstore.lst")
        self.norun = read_list("norun.lst")

    # Support files

    def must(self, cmd, cwd, what):
        status, out = run(cmd, cwd, self.log, 600, self.tools.env)
        if status != 0:
            sys.stderr.write(out[-3000:])
            sys.exit(f"error: {what} failed, see {self.log}")
        return out

    def prepare(self):
        if self.work.exists():
            if not (self.work / ".acats-work").exists() \
                    and any(self.work.iterdir()):
                sys.exit(f"error: {self.work} exists and isn't a work "
                         "directory of this script; not touching it")
            shutil.rmtree(self.work)
        self.support.mkdir(parents=True)
        (self.work / ".acats-work").touch()
        shutil.copytree(SUITE / "tests", self.tests)
        if self.tools.builtins:
            libdir = self.work / "clang/lib/wasm32-unknown-wasip1"
            libdir.mkdir(parents=True)
            shutil.copy(self.tools.builtins,
                        libdir / "libclang_rt.builtins.a")

        for f in (SUITE / "support").iterdir():
            if f.suffix in (".ada", ".a", ".tst", ".adb"):
                shutil.copy(f, self.support)

        out_exe = "impbit" + self.tools.exe
        self.must(self.tools.make("impbit.adb", out_exe), self.support,
                  "building impbit")
        if self.device:
            self.device.prepare(self.tools.abi, self.tools.api)
            impbit = self.stripped(Program(
                None, "impbit", self.support / out_exe, self.log))
            _, out = self.device.run([[impbit]])["impbit"]
        else:
            out = self.must([*self.tools.runner, self.support / out_exe],
                            self.support, "running impbit")
        bits = int(out.split()[0])
        # Long_Long_Long_Integer is as wide as two addresses
        max_int = 2 ** (2 * bits - 1) - 1

        values = {
            "ACATS4GNATDIR": str(self.work),
            "ACATS4GNATBIT": str(bits),
            "ACATS4GNATINSN": "nop",
            "ACATS4GNATMAXINT": str(max_int),
            "ACATS4GNATMININT": str(-max_int - 1),
        }
        for src, dst in (("impdef.a", "impdef.a"),
                         ("macro.dfs", "MACRO.DFS"),
                         ("tsttests.dat", "TSTTESTS.DAT")):
            text = (SUITE / "support" / src).read_text("latin-1")
            for key, value in values.items():
                text = text.replace(key, value)
            (self.support / dst).write_text(text, "latin-1")

        for f in sorted(self.support.glob("*.ada")) + \
                sorted(self.support.glob("*.a")):
            # Some hold no unit of their own: run_all.sh ignores errors too
            run(["gnatchop", "-w", f], self.support, self.log, 60)

        # macrosub expands the .tst files.  It runs on the host, so it is
        # always built with the host's GNAT.
        self.must(["gnatmake", "-q", "-gnatws", "macrosub.adb"], self.support,
                  "building macrosub")
        self.must(["./macrosub"], self.support, "macrosub")
        for pattern in ("*.ali", "*.o"):
            for f in self.support.glob(pattern):
                f.unlink()
        (self.support / "macrosub").unlink()

        for f in sorted((SUITE / "tests").glob("c*/*.c")):
            self.must(self.tools.cc(f), self.support, f"compiling {f.name}")
        for f in self.support.glob("*.adt"):
            self.must(["gnatchop", "-w", f], self.support, "gnatchop")

        # Compile what compiles, as run_all.sh does: the support units for
        # annexes the runtime does not have are only missed by their tests.
        for pattern in ("*.ads", "*.adb"):
            units = sorted(f.name for f in self.support.glob(pattern))
            cmd = self.tools.make(units[0], flags=["-k", "-gnato", "-gnatE"])
            at = cmd.index(units[0])
            cmd[at:at + 1] = units
            run(cmd, self.support, self.log, 1200, self.tools.env)
        for unit in ("report", "impdef", "tctouch"):
            if not (self.support / f"{unit}.ali").exists():
                sys.exit(f"error: support unit {unit} did not compile, "
                         f"see {self.log}")

    # Tests

    def select(self, patterns):
        """The tests matching patterns (chapters or name prefixes)."""
        found = []
        chapters = sorted(d.name for d in self.tests.iterdir() if d.is_dir())
        for chapter in chapters:
            names = {f.name[:7] if len(f.stem) > 7 else f.stem
                     for f in (self.tests / chapter).iterdir()
                     if f.suffix in SOURCE_SUFFIXES}
            for name in sorted(names - self.norun):
                if not patterns or chapter in patterns or \
                        any(name.startswith(p) for p in patterns):
                    found.append((chapter, name))
        return found

    def main_of(self, name, where):
        """The main subprogram's file, found the way run_all.sh does."""
        for pattern in (f"{name}.adb", f"{name}*m.adb", f"{name}[0-9].adb",
                        f"{name}[a-z].adb"):
            files = sorted(where.glob(pattern))
            if files:
                return files[-1].name
        return None

    def build_test(self, chapter, name):
        """Build a test; return its outcome, if it is known already, and the
        Program to run otherwise."""
        where = self.tests / chapter / name
        where.mkdir()
        log = where / f"{name}.log"
        sources = [f for f in sorted((self.tests / chapter).glob(f"{name}*"))
                   if f.is_file() and f.suffix in SOURCE_SUFFIXES]
        run(["gnatchop", "-c", "-w", *sources], where, log, 60)
        for f in REMOVE.get(name, ()):
            (where / f).unlink(missing_ok=True)
        main = self.main_of(name, where)
        if main is None:
            return "BUILD", None

        flags = ["-gnat2012", f"-I{self.support}"]
        if name in self.dynamic_elab:
            flags.append("-gnatE")
        if name in self.stack_check:
            flags.append("-fstack-check")
        if name in self.float_store and self.tools.target == "gcc":
            flags.append("-ffloat-store")

        exe = where / (Path(main).stem + self.tools.exe)
        objects = [self.support / f"{o}.o" for o in C_OBJECTS.get(name, ())]
        status, out = run(self.tools.make(main, exe, flags, objects), where,
                          log, self.timeout, self.tools.env)
        if "BUG DETECTED" in out or "PLEASE submit a bug report" in out:
            return "CRASH", None
        if status is None:
            return "TIMEOUT", None
        if status != 0 or not exe.exists():
            unsupported = NOT_IN_RUNTIME.search(out)
            return "UNSUPPORTED" if unsupported else "BUILD", None
        return None, Program(chapter, name, exe, log)

    @staticmethod
    def classify(status, out, must_raise=False):
        #  The last verdict counts: the cz tests exercise the package that
        #  reports results, and have it report failures first.
        verdicts = list(re.finditer(r"^(====|\+\+\+\+|!!!!|\*\*\*\*) ", out,
                                    re.M))
        if verdicts:
            outcome = {"====": "PASS", "++++": "NA", "!!!!": "TENTATIVE",
                       "****": "FAIL"}[verdicts[-1].group(1)]
            #  What happens after the verdict counts too: a crash or a hang
            #  there is a failure, and so is the lack of one where the test
            #  requires that the program end with an unhandled exception
            if outcome in GOOD:
                if status is None:
                    return "TIMEOUT"
                if must_raise:
                    #  The report of the unhandled exception, which ends the
                    #  program after the verdict
                    raised = re.search(r"^raised [A-Z_.]+ ",
                                       out[verdicts[-1].end():], re.M)
                    if status == 0 or not raised:
                        return "BADEXIT"
                elif status != 0:
                    return "BADEXIT"
            return outcome
        if "asking not implemented" in out:
            return "UNSUPPORTED"
        return "TIMEOUT" if status is None else "NORESULT"

    def clean_test(self, chapter, name):
        if self.keep:
            return
        for f in (self.tests / chapter / name).iterdir():
            if f.suffix in (".o", ".ali", ".wasm", ".js") \
                    or os.access(f, os.X_OK) and not f.suffix:
                f.unlink()

    def run_group(self, group):
        """Run tests that share a directory, in order."""
        rundir = self.work / "run" / group[0][1]
        rundir.mkdir(parents=True)
        results = []
        for chapter, name in group:
            outcome, program = self.build_test(chapter, name)
            if program:
                for _ in range(FLAKY_TRIES if name in FLAKY else 1):
                    status, out = run([*self.tools.runner, program.exe],
                                      rundir, program.log, self.timeout)
                    outcome = self.classify(status, out, name in MUST_RAISE)
                    if outcome != "FAIL":
                        break
            results.append((name, outcome))
            self.clean_test(chapter, name)
        shutil.rmtree(rundir, ignore_errors=True)
        return results

    def stripped(self, program):
        """The program with a stripped copy, for the device: the debug
        information of the runtime is most of its size."""
        copy = program.exe.with_name(program.exe.name + ".stripped")
        self.must([self.tools.strip, "-o", copy, program.exe],
                  program.exe.parent, "llvm-strip")
        return program._replace(stripped=copy)

    def build_group(self, group):
        """Build tests that share a directory, to run on the device; return
        the outcomes known already, and the programs to run."""
        built = [(name, *self.build_test(chapter, name))
                 for chapter, name in group]
        return ([(name, outcome) for name, outcome, _ in built if outcome],
                [self.stripped(p) for _, _, p in built if p])

    def run_batch(self, groups):
        """Run groups of programs on the device."""
        results = []
        outputs = self.device.run(groups)
        for program in (p for g in groups for p in g):
            status, out = outputs[program.name]
            for left in reversed(range(
                    FLAKY_TRIES if program.name in FLAKY else 1)):
                with open(program.log, "a", encoding="latin-1") as f:
                    f.write(f"$ {program.exe.name} (on the device)\n{out}")
                    f.write("[timeout]\n" if status is None
                            else f"[exit {status}]\n")
                outcome = self.classify(status, out,
                                        program.name in MUST_RAISE)
                if outcome != "FAIL" or not left:
                    break
                status, out = self.device.run([[program]])[program.name]
            program.stripped.unlink()
            results.append((program.name, outcome))
            self.clean_test(program.chapter, program.name)
        return results

    def on_host(self, groups, jobs):
        """Run the groups of tests here; yield lists of (name, outcome)."""
        with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
            pending = [pool.submit(self.run_group, g) for g in groups]
            for done in concurrent.futures.as_completed(pending):
                yield done.result()

    def on_device(self, groups, jobs):
        """Build the groups of tests here, and run them in batches on the
        device, one batch at a time; yield lists of (name, outcome)."""
        batches = []
        batch, tests, size = [], 0, 0
        with concurrent.futures.ThreadPoolExecutor(jobs) as pool, \
                concurrent.futures.ThreadPoolExecutor(1) as runner:
            pending = [pool.submit(self.build_group, g) for g in groups]
            try:
                for done in concurrent.futures.as_completed(pending):
                    results, programs = done.result()
                    yield results
                    if programs:
                        batch.append(programs)
                        tests += len(programs)
                        size += sum(p.stripped.stat().st_size
                                    for p in programs)
                    if tests >= Device.BATCH_TESTS or \
                            size >= Device.BATCH_BYTES:
                        batches.append(runner.submit(self.run_batch, batch))
                        batch, tests, size = [], 0, 0
                    while batches and batches[0].done():
                        yield batches.pop(0).result()
                if batch:
                    batches.append(runner.submit(self.run_batch, batch))
                for done in batches:
                    yield done.result()
            except BaseException:
                #  Don't go on without the device, nor after an interruption
                self.device.stopped = True
                pool.shutdown(wait=False, cancel_futures=True)
                runner.shutdown(wait=False, cancel_futures=True)
                raise

    def run_all(self, selected, jobs):
        groups = collections.OrderedDict()
        for chapter, name in selected:
            groups.setdefault(FOLLOWS.get(name, name), []).append(
                (chapter, name))
        results = {}
        tty = sys.stdout.isatty()
        run_groups = self.on_device if self.device else self.on_host
        for outcomes in run_groups(groups.values(), jobs):
            for name, outcome in outcomes:
                results[name] = outcome
                if outcome not in GOOD and outcome != "UNSUPPORTED":
                    print(f"{outcome:<12}{name}", flush=True)
            if tty:
                print(f"{len(results)}/{len(selected)}", end="\r",
                      flush=True)
        return dict(sorted(results.items()))


def report(results):
    """Print a summary; return whether no test failed."""
    print("\nSummary:")
    count = collections.Counter(results.values())
    for outcome, text in OUTCOMES.items():
        if count[outcome]:
            print(f"  {count[outcome]:5}  {outcome:<12}{text}")
    print(f"  {len(results):5}  total")
    return all(o in GOOD or o == "UNSUPPORTED" for o in results.values())


def main():
    parser = argparse.ArgumentParser(
        description="Run GCC's ACATS 4 suite against GNAT LLVM.")
    parser.add_argument("tests", nargs="*",
                        help="chapters (c3, cxa) or test name prefixes "
                        "(default: all)")
    parser.add_argument("--target", choices=("native", "wasi", "emcc", "android",
                                               "gcc"),
                        default="native")
    parser.add_argument("--bindir", type=Path,
                        default=ROOT / "llvm-interface/bin",
                        help="directory of llvm-gnatmake etc.")
    parser.add_argument("--rts", help="runtime directory (required for wasi)")
    parser.add_argument("--sysroot", default=os.environ.get("WASI_SYSROOT"),
                        help="wasi sysroot (default: $WASI_SYSROOT)")
    parser.add_argument("--builtins", default=os.environ.get("WASI_BUILTINS"),
                        help="compiler-rt builtins library to link wasi "
                        "programs with, if clang doesn't have its own "
                        "(default: $WASI_BUILTINS)")
    parser.add_argument("--emcc", default=os.environ.get("EMCC"),
                        help="emcc for target emcc (default: $EMCC)")
    parser.add_argument("--adb", default=os.environ.get("ADB") or "adb",
                        help="adb command for target android, with options "
                        "if needed; under WSL, it may be the Windows adb.exe "
                        "(default: $ADB, or adb)")
    parser.add_argument("--api", type=int,
                        default=int(os.environ.get("ANDROID_API", 29)),
                        help="API level to build for, for target android "
                        "(default: $ANDROID_API, or 29)")
    parser.add_argument("--on-host", action="store_true",
                        help="for target android with an x86_64 runtime: run "
                        "static executables here, on x86_64 Linux, and not on "
                        "a device")
    parser.add_argument("--device-jobs", type=int, default=4,
                        help="tests to run at a time on the device "
                        "(default: 4)")
    parser.add_argument("--device-dir",
                        default="/data/local/tmp/gnat-llvm-acats",
                        help="directory to use on the device, in "
                        "/data/local/tmp, deleted before and after (default: "
                        "%(default)s)")
    parser.add_argument("-g", dest="debug", action="store_true",
                        help="compile the tests with debug information")
    parser.add_argument("-O", dest="opt", default="2", metavar="LEVEL")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--timeout", type=int, default=300,
                        help="seconds for each build and each run")
    parser.add_argument("--work", type=Path,
                        help="work directory, erased first "
                        "(default: work/TARGET next to this script)")
    parser.add_argument("--keep", action="store_true",
                        help="keep objects and executables")
    args = parser.parse_args()
    args.opt = "O" + args.opt
    args.work = args.work or HERE / "work" / args.target

    if not SUITE.is_dir():
        sys.exit(f"error: {SUITE} not found, see README.md for the GCC "
                 "checkout")
    for tool in ("gnatchop", "gnatmake"):
        if not shutil.which(tool):
            sys.exit(f"error: {tool} (host GNAT) not in PATH")
    tools = Toolchain(args)
    if not shutil.which(tools.tool("gnatmake")):
        sys.exit(f"error: {tools.tool('gnatmake')} not found")
    if tools.runner and not shutil.which(str(tools.runner[0])):
        sys.exit(f"error: {tools.runner[0]} not in PATH")

    device = None
    if args.target == "android" and not args.on_host:
        #  Clean the device when stopped by a signal too, but not by one that
        #  is ignored, as nohup does with SIGHUP
        for number in (signal.SIGTERM, signal.SIGHUP):
            if signal.getsignal(number) != signal.SIG_IGN:
                signal.signal(number, lambda n, _: sys.exit(128 + n))
        device = Device(args)
    suite = Suite(args, tools, device)
    try:
        print("Preparing support files...", flush=True)
        suite.prepare()
        selected = suite.select(args.tests)
        if not selected:
            sys.exit("error: no such tests")
        print(f"Running {len(selected)} tests, {args.jobs} at a time",
              flush=True)
        results = suite.run_all(selected, args.jobs)
    except DeviceError as error:
        sys.exit(f"error: {error}\nThe run is incomplete: no results")
    finally:
        if device:
            device.finish()

    summary = args.work / "results.txt"
    summary.write_text("".join(f"{n} {o}\n" for n, o in results.items()))
    ok = report(results)
    print(f"\nResults: {summary}\n"
          f"Logs:    {args.work}/tests/CHAPTER/TEST/TEST.log")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
