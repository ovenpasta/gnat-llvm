#!/usr/bin/env python3
"""Run gnat.dg, GCC's regression suite for GNAT, against GNAT LLVM.

The suite is taken from llvm-interface/gcc (gcc/testsuite/gnat.dg), the GCC
checkout GNAT LLVM is built from.  It is written for DejaGnu; this interprets
the directives it uses the way DejaGnu and GCC's lib/*.exp do.

Targets:
  native  llvm-gnatmake, native runtime
  gcc     the GNAT (GCC) found in PATH.  This is the control: what fails
          here is the fault of the test or of this script, not of GNAT LLVM

See README.md for usage.
"""

import argparse
import collections
import concurrent.futures
import fnmatch
import os
import platform
import re
import resource
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
SUITE = ROOT / "llvm-interface/gcc/gcc/testsuite/gnat.dg"

#  The options each test of sso is run with, as sso.exp does
SSO_OPTIONS = ["-O0", "-O1 -fno-inline", "-O2", "-O3 -finline-functions",
               "-Os", "-Og -g"]

#  Outcomes, from the least to the most serious, and which are a success
GOOD = ("PASS", "XFAIL", "UNSUPPORTED")
OUTCOMES = {
    "PASS": "passed",
    "XFAIL": "failed, as the test itself says it does",
    "UNSUPPORTED": "not for this target or compiler",
    "EXCESS": "another message that the test does not expect",
    "MISSING": "a diagnostic that the test expects was not given",
    "REJECTED": "an error that the test does not expect",
    "SCAN": "the generated code or a dump is not as expected",
    "LINK": "compiled, but did not link",
    "RUN": "the program failed",
    "OUTPUT": "the program's output is not as expected",
    "TIMEOUT": "the compiler or the program did not finish in time",
    "CRASH": "compiler crash",
    "ERROR": "this script cannot interpret the test",
}

#  What a compiler crash looks like: GNAT's bug box, an internal error of GCC,
#  a crash or a fatal error in LLVM
CRASH = re.compile(
    r"BUG DETECTED|PLEASE submit a bug report|[Ii]nternal compiler error"
    r"|LLVM ERROR|Error reporting routines re-entered"
    r"|\bgnat1: .*(Assertion|terminated)")

#  What GNAT LLVM says about features it doesn't have
UNSUPPORTED = {
    "reverse storage order": re.compile(
        r"error: reverse storage order for \S+ not supported by LLVM"),
    "convention C++": re.compile(r"error: Convention C\+\+ not supported"),
}

#  The outcomes that a test can't expect with dg-xfail-if
NEVER_EXPECTED = ("TIMEOUT", "CRASH", "ERROR")

#  What the compiler says when it has a reason not to make an object file
FAILURE = re.compile(r": error: |^cannot generate code for file |gnat1: \S")

#  Lines of the compiler's output that don't count, from prune.exp and
#  gnat-dg.exp
PRUNE = re.compile(
    r"gnatmake|compilation abandoned|fatal error: maximum errors reached"
    r"|linker input file|: In (function|method) |: At top level:"
    r"|: note: |warning: .*requires executable stack"
    r"|NOTE: This behaviour is deprecated and will be removed"
    r"|lto.*: warning: using serial compilation of ")

#  Checks that read what only GCC writes.  A test is compiled and run without
#  them for GNAT LLVM.
GCC_SCANS = re.compile(r"scan-(tree|ipa|rtl)-dump|scan-stack-usage"
                       r"|cleanup-|run-gcov")

#  Options that only GCC knows, that the front end or clang, which links,
#  rejects instead of ignoring them.  With -dA, GCC comments the debug
#  information in its assembly output, and the tests that use it look for these
#  comments.
GCC_OPTIONS = re.compile(r"-dA|--param=.*|-fdump-(tree|ipa|rtl)-.*"
                         r"|-fstrict-volatile-bitfields"
                         r"|-fharden-control-flow-redundancy"
                         r"|-fno-hardcfr-check-exceptions")

#  Options for which GCC's back end gives diagnostics, that GNAT LLVM does not
GCC_WARNINGS = re.compile(r"-Winline|-Wstack-usage=.*|-Wuninitialized"
                          r"|-fharden-control-flow-redundancy")

#  What the targets named in the directives stand for.  None: depends on the
#  compiler, see Compiler.
EFFECTIVE_TARGETS = {"lp64": True, "llp64": False, "ilp32": False,
                     "string_merging": True, "lto": True, "sse_runtime": True,
                     "store_merge": True}


class DirectiveError(Exception):
    """A directive that this script cannot interpret."""


def split_list(text):
    """Split a Tcl list into its elements."""
    words, pos = [], 0
    while True:
        while pos < len(text) and text[pos].isspace():
            pos += 1
        if pos == len(text):
            return words
        start = pos
        if text[pos] == "{":
            depth = 0
            while pos < len(text):
                if text[pos] == "\\":
                    pos += 1
                elif text[pos] == "{":
                    depth += 1
                elif text[pos] == "}":
                    depth -= 1
                    if depth == 0:
                        break
                pos += 1
            else:
                raise DirectiveError(f"unbalanced braces: {text}")
            words.append(text[start + 1:pos])
            pos += 1
        elif text[pos] == '"':
            pos += 1
            while pos < len(text) and text[pos] != '"':
                pos += 2 if text[pos] == "\\" else 1
            if pos >= len(text):
                raise DirectiveError(f"unbalanced quotes: {text}")
            words.append(unescape(text[start + 1:pos]))
            pos += 1
        else:
            while pos < len(text) and not text[pos].isspace():
                pos += 2 if text[pos] == "\\" else 1
            words.append(unescape(text[start:pos]))


def unescape(text):
    """Do Tcl's backslash substitution."""
    special = {"n": "\n", "t": "\t", "r": "\r"}
    return re.sub(r"\\(.)", lambda m: special.get(m[1], m[1]), text,
                  flags=re.S)


class Selector:
    """The { target ... } and { xfail ... } arguments of directives."""

    def __init__(self, triple, effective):
        self.triple = triple
        self.effective = effective

    def name(self, word):
        if "-" in word or "*" in word:
            return fnmatch.fnmatchcase(self.triple, word)
        if word not in self.effective:
            raise DirectiveError(f"unknown effective target {word}")
        return self.effective[word]

    def matches(self, text):
        """Evaluate a list of targets, or an expression with !, && and ||."""
        words = split_list(text)
        if not words:
            return False
        if words[0] == "!":
            return not self.matches(" ".join(
                "{" + w + "}" if " " in w else w for w in words[1:]))
        for operator, combine in (("||", any), ("&&", all)):
            if operator in words:
                parts, part = [], []
                for word in words:
                    if word == operator:
                        parts.append(part)
                        part = []
                    else:
                        part.append("{" + word + "}" if " " in word else word)
                return combine(self.matches(" ".join(p))
                               for p in [*parts, part])
        return any(self.matches(w) if " " in w.strip() else
                   self.name(w.strip()) for w in words)

    def parse(self, text):
        """Interpret "target ..." or "xfail ..."; return whether the directive
        applies, and whether it is expected to fail."""
        words = text.split(None, 1)
        if not words:
            return True, False
        if words[0] not in ("target", "xfail"):
            raise DirectiveError(f"unknown selector {text}")
        matches = self.matches(words[1])
        return ((matches, False) if words[0] == "target"
                else (True, matches))


#  A diagnostic: the line is None for one without a line number
Message = collections.namedtuple("Message", "kind line regexp xfail")


class Test:
    """The directives of a test, for one compiler."""

    DIRECTIVE = re.compile(r"\{\s+(dg-[-a-z]+)\s+(.*)\s+\}")

    def __init__(self, source, selector):
        self.source = source
        self.selector = selector
        self.action = "compile"
        self.skip = None
        self.options = []
        self.messages = []
        self.prune = []
        self.output = ""
        self.finals = []
        self.excess = self.xfail = self.should_fail = False

        text = source.read_text("latin-1")
        for number, line in enumerate(text.split("\n"), 1):
            for match in self.DIRECTIVE.finditer(line):
                self.directive(number, match[1], split_list(match[2]))

    def applies(self, args, index):
        if len(args) <= index:
            return True, False
        return self.selector.parse(args[index])

    def directive(self, number, name, args):
        if name == "dg-do":
            applies, xfail = self.applies(args, 1)
            if applies:
                self.action, self.skip = args[0], None
                self.xfail |= xfail
            else:
                target = args[1].split(None, 1)[1].strip()
                self.skip = f"only for {target}"
        elif name in ("dg-options", "dg-additional-options"):
            if self.applies(args, 1)[0]:
                if name == "dg-options":
                    self.options = []
                self.options += args[0].split()
        elif name in ("dg-error", "dg-warning", "dg-message", "dg-bogus"):
            applies, xfail = self.applies(args, 2)
            if applies:
                self.messages.append(Message(
                    name[3:], self.line(number, args), args[0], xfail))
        elif name == "dg-output":
            if self.applies(args, 1)[0]:
                self.output += args[0]
        elif name == "dg-final":
            for command in args:
                self.finals.append(split_list(command))
        elif name == "dg-excess-errors":
            self.excess |= self.applies(args, 1)[0]
        elif name == "dg-prune-output":
            self.prune.append(args[0])
        elif name == "dg-skip-if":
            if self.selector.matches(args[1]) and self.options_match(args[2:]):
                self.skip = self.skip or args[0]
        elif name == "dg-xfail-if":
            if self.selector.matches(args[1]) and self.options_match(args[2:]):
                self.xfail = True
        elif name == "dg-shouldfail":
            self.should_fail = True
        elif name == "dg-require-effective-target":
            if not self.selector.matches(args[0]):
                self.skip = self.skip or f"needs {args[0]}"
        elif name == "dg-require-stack-check":
            pass  # both compilers have -fstack-check
        elif name == "dg-additional-sources":
            pass  # gnatmake finds them, next to the test
        else:
            raise DirectiveError(f"unknown directive {name}")

    def options_match(self, args):
        """The include and exclude lists of options of dg-skip-if."""
        def found(patterns):
            return any(all(any(fnmatch.fnmatchcase(o, p) for o in
                               ["", *self.options]) for p in pattern.split())
                       for pattern in split_list(patterns))
        return ((not args or found(args[0]))
                and not (len(args) > 1 and args[1] and found(args[1])))

    @staticmethod
    def line(number, args):
        if len(args) < 4:
            return number
        where = args[3]
        if where == ".":
            return number
        if re.fullmatch(r"\.[+-]\d+", where):
            return number + int(where[1:])
        if not where.isdigit():
            raise DirectiveError(f"unknown line {where}")
        return int(where) or None

    def check_messages(self, output):
        """Compare the compiler's output with the messages expected; return a
        list of (outcome, reason)."""
        lines = [s for s in output.split("\n") if s.strip()]
        problems = []
        for message in self.messages:
            #  As in gcc-dg.exp: any file will do, and there is a column
            where = f".+:{message.line}:.*[0-9]+: .*" if message.line else ".*"
            regexp = re.compile(f"{where}(?:{message.regexp})")
            rest = [s for s in lines if not regexp.match(s)]
            found = len(rest) < len(lines)
            lines = rest
            if found == (message.kind == "bogus") and not message.xfail:
                at = f"line {message.line}: " if message.line else ""
                problems.append(
                    ("EXCESS" if found else "MISSING",
                     f"{at}{message.kind} \"{message.regexp}\""))
        if not self.excess:
            for line in lines:
                if PRUNE.search(line) or \
                        any(re.search(p, line) for p in self.prune):
                    continue
                known = re.search(r"(^|:\d+:\d+: )(warning|info|\(style\)|"
                                  r"(low|medium|high): )", line)
                problems.append(("EXCESS" if known else "REJECTED",
                                 line.strip()))
        return problems


class Compiler:
    def __init__(self, args):
        self.gcc = args.target == "gcc"
        self.options = args.options.split()
        self.args = [f"--RTS={args.rts.resolve()}"] if args.rts else []
        if self.gcc:
            self.gnatmake = shutil.which("gnatmake")
        else:
            self.gnatmake = shutil.which(args.bindir.resolve()
                                         / "llvm-gnatmake")
        if not self.gnatmake:
            sys.exit("error: gnatmake not found")
        self.selector = Selector(
            f"{platform.machine()}-pc-linux-gnu",
            dict(EFFECTIVE_TARGETS, strub=self.gcc,
                 no_fsanitize_address=False))
        self.env = dict(os.environ, LC_ALL="C")
        for name in ("ADA_INCLUDE_PATH", "ADA_OBJECTS_PATH",
                     "ADA_PROJECT_PATH"):
            self.env.pop(name, None)

    def command(self, test, options, output):
        """The gnatmake command, as gnat.exp and gnat-dg.exp make it."""
        #  gnatmake doesn't know GCC's -w
        options = [p for o in options for p in
                   (["-cargs", "-w", "-margs"] if o == "-w" else [o])]
        cmd = [self.gnatmake, *self.args, "-q", "-f", test.source,
               *self.options, *options]
        if test.action == "compile":
            return [*cmd, "-margs", "-c", "-u", "-S", "-o", output]
        if test.action == "assemble":
            return [*cmd, "-margs", "-c", "-u"]
        return [*cmd, "-margs", "-o", output]


class Suite:
    def __init__(self, args, compiler):
        self.compiler = compiler
        self.timeout = args.timeout
        self.memory = args.memory << 20
        self.keep = args.keep
        self.work = args.work.resolve()

    def prepare(self):
        mark = self.work / ".gnat-dg-work"
        if self.work.exists():
            if not mark.exists() and any(self.work.iterdir()):
                sys.exit(f"error: {self.work} exists and isn't a work "
                         "directory of this script; not touching it")
            shutil.rmtree(self.work)
        self.work.mkdir(parents=True)
        mark.touch()

    @staticmethod
    def select(patterns):
        """The tests matching patterns: (name, source, options)."""
        tests = [(f.stem, f, []) for f in SUITE.glob("*.adb")]
        tests += [(f"specs/{f.stem}", f, [])
                  for f in (SUITE / "specs").glob("*.ads")]
        tests += [(f"gcov/{f.stem}", f, [])
                  for f in (SUITE / "gcov").glob("*.adb")]
        tests += [(f"sso/{f.stem}{o.split()[0]}", f, o.split())
                  for f in (SUITE / "sso").glob("*.adb") for o in SSO_OPTIONS]
        return sorted(t for t in tests if not patterns or
                      any(fnmatch.fnmatchcase(t[0], p) for p in patterns))

    def run(self, cmd, cwd, log, memory):
        """Run cmd, append it and its output to log; return (status, output).

        The status is None if it timed out; its process group is killed.
        """
        def limits():
            resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
            if memory:
                resource.setrlimit(resource.RLIMIT_AS, (memory, memory))

        cmd = [str(c) for c in cmd]
        proc = subprocess.Popen(
            cmd, cwd=cwd, env=self.compiler.env, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            start_new_session=True, preexec_fn=limits)
        try:
            out, _ = proc.communicate(timeout=self.timeout)
            status = proc.returncode
        except subprocess.TimeoutExpired:
            os.killpg(proc.pid, signal.SIGKILL)
            out, _ = proc.communicate()
            status = None
        out = out.decode("latin-1").replace("\r\n", "\n")
        with open(log, "a", encoding="latin-1") as f:
            f.write(f"$ {' '.join(cmd)}\n{out}")
            f.write("[timeout]\n" if status is None else f"[exit {status}]\n")
        return status, out

    def run_test(self, name, source, options):
        """Run a test; return its outcome and the reason."""
        where = self.work / "tests" / name
        where.mkdir(parents=True)
        log = where / "log"
        try:
            test = Test(source, self.compiler.selector)
            problems, note = self.problems(test, options, where, log)
        except (DirectiveError, re.error) as error:
            return "ERROR", str(error)
        if test.skip:
            return "UNSUPPORTED", test.skip
        if not self.keep:
            for f in where.iterdir():
                if f != log:
                    shutil.rmtree(f) if f.is_dir() else f.unlink()
        if not problems:
            return "PASS", note
        with open(log, "a", encoding="latin-1") as f:
            for problem in problems:
                f.write("%s: %s\n" % problem)
        #  The worst one counts
        order = list(OUTCOMES)
        outcome, reason = max(problems, key=lambda p: order.index(p[0]))
        reason = reason.replace("\n", "\\n")
        if test.xfail and outcome not in NEVER_EXPECTED:
            return "XFAIL", reason
        return outcome, reason

    def problems(self, test, options, where, log):
        """Do what the test says; return a list of (outcome, reason), and a
        note about what was not checked."""
        if test.skip:
            return [], ""
        if test.action not in ("compile", "assemble", "link", "run"):
            raise DirectiveError(f"unknown action {test.action}")
        compiler = self.compiler
        options = [*options, *test.options]
        no_comments = not compiler.gcc and "-dA" in options
        skipped = []
        if not compiler.gcc:
            warnings = [o for o in options if GCC_WARNINGS.fullmatch(o)]
            options = [o for o in options if not GCC_OPTIONS.fullmatch(o)]
        #  The address sanitizer reserves terabytes
        memory = 0 if "-fsanitize=address" in options else self.memory

        suffix = {"compile": ".s", "assemble": ".o"}.get(test.action, ".exe")
        output = where / (test.source.stem + suffix)
        status, out = self.run(compiler.command(test, options, output),
                               where, log, memory)
        if status is None:
            return [("TIMEOUT", "the compiler")], ""
        crash = CRASH.search(out)
        if crash:
            #  The bug box says more on its second line
            box = re.search(r"BUG DETECTED.*\n\| *(.*?) *\|\n", out)
            return [("CRASH", box[1] if box else out[crash.start():]
                     .split("\n")[0])], ""

        if not compiler.gcc:
            for feature, message in UNSUPPORTED.items():
                if message.search(out):
                    test.skip = feature
                    return [], ""

        #  Don't trust a compiler that says nothing, or that says that all is
        #  well: what matters is what it made
        failure = any(FAILURE.search(s) for s in out.split("\n")
                      if "gnatmake: " not in s)
        if test.action in ("compile", "assemble") or status != 0:
            if status != 0 and not failure and not any(where.glob("b~*.o")):
                return [("CRASH", f"exit status {status}, no error")], ""
            #  There is only an .ali file with -gnatc and, for GNAT LLVM, with
            #  -gnatd.F, which is for GNATprove
            made = output.with_suffix(".ali") \
                if any(o.startswith("-gnatc") or o == "-gnatd.F"
                       for o in options) else output
            if status == 0 and not made.exists():
                return [("CRASH", f"no error, and no {made.suffix} file")], ""

        problems = test.check_messages(out)
        if not compiler.gcc and warnings:
            if any(p[0] == "MISSING" for p in problems):
                problems = [p for p in problems if p[0] != "MISSING"]
                skipped.append(f"diagnostics of {warnings[0]}")
        if test.action in ("link", "run") and not output.exists():
            if status != 0 and any(where.glob("b~*.o")):
                problems.append(("LINK", "no executable"))
            elif status == 0:
                problems.append(("LINK", "no error, and no executable"))
            elif not problems:
                problems.append(("REJECTED", "no executable"))
            return problems, ""

        if test.action == "run":
            status, out = self.run([output], where, log, memory)
            if "tasking not implemented" in out:
                test.skip = "needs tasking"
                return [], ""
            if status is None:
                problems.append(("TIMEOUT", "the program"))
            elif (status != 0) != test.should_fail:
                last = out.strip().split("\n")
                raised = [s for s in last if s.startswith("raised ")]
                problems.append(("RUN", f"exit status {status}: "
                                 f"{(raised or last)[-1]}"))
            elif test.output and not re.search(test.output, out, re.S):
                problems.append(("OUTPUT", "output does not match"))

        if not any(p[0] in ("REJECTED", "TIMEOUT") for p in problems):
            for check in test.finals:
                if GCC_SCANS.match(check[0]) and not compiler.gcc \
                        or no_comments and "assembler" in check[0] \
                        or check[0] in ("run-gcov", "cleanup-stack-usage"):
                    skipped.append(check[0])
                else:
                    problems += self.scan(check, where, test.source.stem)
        note = f"without {', '.join(sorted(set(skipped)))}" if skipped else ""
        return problems, note

    def scan(self, check, where, stem):
        """A dg-final check; return a list of (outcome, reason)."""
        match = re.fullmatch(
            r"scan-(assembler|stack-usage|(tree|ipa|rtl)-dump)(-not|-times)?",
            check[0])
        if not match:
            raise DirectiveError(f"unknown check {check[0]}")
        args = check[1:]
        regexp = args.pop(0)
        times = int(args.pop(0)) if match[3] == "-times" else None
        if match[1] == "assembler":
            pattern = f"{stem}.s"
        elif match[1] == "stack-usage":
            pattern = f"{stem}.su"
        else:
            letter = {"tree": "t", "ipa": "i", "rtl": "r"}[match[2]]
            pattern = f"{stem}.ad[bs].[0-9][0-9][0-9]{letter}.{args.pop(0)}"
        if args:
            applies, xfail = self.compiler.selector.parse(args[0])
            if not applies or xfail:
                return []
        files = list(where.glob(pattern))
        if not files:
            return [("SCAN", f"no file {pattern}")]
        text = "".join(f.read_text("latin-1") for f in files)
        #  LLVM separates the directive from its operands with a tab
        text = text.replace("\t.loc\t", "\t.loc ")
        count = len(re.findall(f"(?:{regexp})", text, re.S))
        if (count == times if times is not None else
                (count == 0) == (match[3] == "-not")):
            return []
        return [("SCAN", f"{check[0]} \"{regexp}\""
                 + (f": {count} times, not {times}" if times is not None
                    else ""))]

    def run_all(self, tests, jobs):
        results = {}
        with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
            pending = {pool.submit(self.run_test, *t): t[0] for t in tests}
            try:
                for done in concurrent.futures.as_completed(pending):
                    results[pending[done]] = done.result()
                    yield pending[done], *done.result()
            except BaseException:
                pool.shutdown(wait=False, cancel_futures=True)
                raise


def read_expected(path):
    """Read a file of expected failures: {test: (outcome, group)}, the
    groups: {name: description}, and the number of unsupported tests for each
    reason: {reason: number}."""
    expected, groups, group, unsupported = {}, {}, None, {}
    for number, line in enumerate(path.read_text().split("\n"), 1):
        line = line.strip()
        header = re.fullmatch(r"\[([\w-]+)\] (.+)", line)
        entry = re.fullmatch(r"(\S+) +([A-Z]+) +(\S.*)", line)
        if not line or line.startswith("#"):
            continue
        count = re.fullmatch(r"UNSUPPORTED +(\d+) +(\S.*)", line)
        if count and count[2] not in unsupported:
            unsupported[count[2]] = int(count[1])
        elif header and header[1] not in groups:
            group = header[1]
            groups[group] = header[2]
        elif entry and group and entry[2] in OUTCOMES \
                and entry[1] not in expected:
            expected[entry[1]] = entry[2], group
        else:
            sys.exit(f"error: {path}:{number}: bad or repeated entry: {line}")
    return expected, groups, unsupported


def main():
    parser = argparse.ArgumentParser(
        description=__doc__.split("\n")[0],
        epilog="TESTS are patterns such as 'aggr*' or 'specs/*'.")
    parser.add_argument("tests", nargs="*", metavar="TESTS")
    parser.add_argument("--target", choices=("native", "gcc"),
                        default="native")
    parser.add_argument("-j", "--jobs", type=int, default=os.cpu_count())
    parser.add_argument("--options", default="", help="more options for every "
                        "test, before its own (such as -O2)")
    parser.add_argument("--rts", type=Path, help="runtime directory")
    parser.add_argument("--bindir", type=Path,
                        default=ROOT / "llvm-interface/bin")
    parser.add_argument("--work", type=Path, help="work directory, erased "
                        "first (default: work/TARGET here)")
    parser.add_argument("--expected", type=Path, help="the expected failures "
                        "(default: expected-TARGET.txt here)")
    parser.add_argument("--timeout", type=int, default=120,
                        help="seconds, for each program (default 120)")
    parser.add_argument("--memory", type=int, default=4096,
                        help="megabytes of address space for each program, "
                        "0 for no limit (default 4096)")
    parser.add_argument("--keep", action="store_true",
                        help="keep the files the tests make")
    parser.add_argument("--summary", type=Path,
                        help="append a summary in Markdown to this file")
    args = parser.parse_args()
    args.work = args.work or HERE / "work" / args.target
    args.expected = args.expected or HERE / f"expected-{args.target}.txt"

    if not SUITE.is_dir():
        sys.exit(f"error: no {SUITE}")
    expected, groups, unsupported = read_expected(args.expected)
    suite = Suite(args, Compiler(args))
    tests = suite.select(args.tests)
    if not tests:
        sys.exit("error: no such test")
    suite.prepare()

    start = time.monotonic()
    results = {}
    new, passed = [], []
    for name, outcome, reason in suite.run_all(tests, args.jobs):
        results[name] = outcome, reason
        want = expected.get(name, (None, None))[0]
        if outcome in GOOD:
            if want:
                passed.append(name)
        elif outcome != want:
            new.append(name)
            print(f"{outcome:<12}{name}: {reason}", flush=True)
    new.sort()
    passed.sort()
    stale = [] if args.tests else sorted(expected.keys() - results.keys())

    with open(args.work / "results.txt", "w", encoding="utf-8") as f:
        for name, (outcome, reason) in sorted(results.items()):
            f.write(f"{outcome:<12}{name:<32}{reason}".rstrip() + "\n")

    #  A test that isn't supported any more is a failure too
    skipped = collections.Counter(r for o, r in results.values()
                                  if o == "UNSUPPORTED")
    changed = [] if args.tests else [
        (reason, skipped[reason], unsupported.get(reason, 0))
        for reason in sorted(skipped.keys() | unsupported.keys())
        if skipped[reason] != unsupported.get(reason, 0)]

    counts = collections.Counter(o for o, _ in results.values())
    failures = collections.Counter(
        expected[n][1] for n, (o, _) in results.items()
        if o not in GOOD and expected.get(n, (None,))[0] == o)
    lines = [f"gnat.dg, target {args.target}: {len(results)} tests in "
             f"{time.monotonic() - start:.0f} s", ""]
    lines += [f"{counts[o]:6} {o:<12} {text}"
              for o, text in OUTCOMES.items() if counts[o]]
    if failures:
        lines += ["", "Expected failures:"]
        lines += [f"{failures[g]:6} {g:<20} {text}"
                  for g, text in groups.items() if failures[g]]
    lines.append("")
    for title, names in (("Unexpected failures", new),
                         ("Unexpected passes (remove them from "
                          f"{args.expected.name})", passed),
                         ("Expected failures that don't exist", stale)):
        if names:
            lines.append(f"{title}: {len(names)}")
            lines += [f"  {n}: {' '.join(results.get(n, ()))}" for n in names]
    if changed:
        lines.append(f"Other numbers of unsupported tests than in "
                     f"{args.expected.name}: {len(changed)}")
        lines += [f"  {now}, not {then}: {reason}"
                  for reason, now, then in changed]
    failed = bool(new) or any(now > then for _, now, then in changed)
    if not failed:
        lines.append("No unexpected failures")
    text = "\n".join(lines)
    print(text)
    (args.work / "summary.txt").write_text(text + "\n")
    if args.summary:
        with open(args.summary, "a", encoding="utf-8") as f:
            f.write(f"```\n{text}\n```\n")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
