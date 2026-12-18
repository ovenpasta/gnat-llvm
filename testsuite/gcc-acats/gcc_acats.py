#!/usr/bin/env python3
"""Run the ACATS 4 suite shipped with GCC against GNAT LLVM.

The suite is taken from llvm-interface/gcc (gcc/testsuite/ada/acats-4), the
GCC checkout GNAT LLVM is built from.  This does the job of that directory's
run_all.sh, which only works from a GCC build tree, and adds parallelism and a
WebAssembly target.

Targets:
  native  llvm-gnatmake, native runtime
  wasi    llvm-gnatmake for wasm32-wasip1, run under node:wasi
  emcc    llvm-gnatmake for wasm32 with an Emscripten runtime, linked by
          emcc and run under node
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
import shutil
import signal
import subprocess
import sys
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
        return [self.tool("gcc"), "-c", "-" + self.opt, *self.cc_args, source]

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
    def __init__(self, args, tools):
        self.tools = tools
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

    def run_test(self, chapter, name, rundir):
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
            return "BUILD"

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
            return "CRASH"
        if status is None:
            return "TIMEOUT"
        if status != 0 or not exe.exists():
            return "UNSUPPORTED" if NOT_IN_RUNTIME.search(out) else "BUILD"

        status, out = run([*self.tools.runner, exe], rundir, log,
                          self.timeout)
        return self.classify(status, out, name in MUST_RAISE)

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

    def run_group(self, group):
        """Run tests that share a directory, in order."""
        rundir = self.work / "run" / group[0][1]
        rundir.mkdir(parents=True)
        results = []
        for chapter, name in group:
            outcome = self.run_test(chapter, name, rundir)
            results.append((name, outcome))
            if not self.keep:
                where = self.tests / chapter / name
                for f in where.iterdir():
                    if f.suffix in (".o", ".ali", ".wasm", ".js") \
                            or os.access(f, os.X_OK) and not f.suffix:
                        f.unlink()
        shutil.rmtree(rundir, ignore_errors=True)
        return results

    def run_all(self, selected, jobs):
        groups = collections.OrderedDict()
        for chapter, name in selected:
            groups.setdefault(FOLLOWS.get(name, name), []).append(
                (chapter, name))
        results = {}
        tty = sys.stdout.isatty()
        with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
            pending = [pool.submit(self.run_group, g)
                       for g in groups.values()]
            for done in concurrent.futures.as_completed(pending):
                for name, outcome in done.result():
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
    parser.add_argument("--target", choices=("native", "wasi", "emcc", "gcc"),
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

    suite = Suite(args, tools)
    print("Preparing support files...", flush=True)
    suite.prepare()
    selected = suite.select(args.tests)
    if not selected:
        sys.exit("error: no such tests")
    print(f"Running {len(selected)} tests, {args.jobs} at a time", flush=True)
    results = suite.run_all(selected, args.jobs)

    summary = args.work / "results.txt"
    summary.write_text("".join(f"{n} {o}\n" for n, o in results.items()))
    ok = report(results)
    print(f"\nResults: {summary}\n"
          f"Logs:    {args.work}/tests/CHAPTER/TEST/TEST.log")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
