"""Runner regression tests: synthetic Test262 cases through the real AWK CLI."""
import contextlib
import io
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "tools"))

import scenarios as sc  # noqa: E402
import test262  # noqa: E402
from engine import Engine  # noqa: E402

AWKS = [a for a in ("mawk", "gawk") if shutil.which(a)]

ASSERT = """
function Test262Error(message) { this.message = message || ""; }
Test262Error.prototype.toString = function () { return "Test262Error: " + this.message; };
var assert = {};
assert.sameValue = function (a, b, m) { if (a !== b) throw new Test262Error(m || "not same"); };
"""
STA = "function $DONOTEVALUATE() { throw 'Test262: This statement should not be evaluated.'; }\n"
DONE = """
function $DONE(error) {
  if (error) print('Test262:AsyncTestFailure:' + error);
  else print('Test262:AsyncTestComplete');
}
"""


def meta(**kw):
    out = ["/*---", "description: synthetic"]
    for k, v in kw.items():
        if isinstance(v, list):
            out.append(f"{k}: [{', '.join(v)}]")
        elif isinstance(v, dict):
            out.append(f"{k}:")
            out += [f"  {a}: {b}" for a, b in v.items()]
        else:
            out.append(f"{k}: {v}")
    out.append("---*/")
    return "\n".join(out) + "\n"


class Base:
    timeout = 300

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, True)
        (self.tmp / "harness").mkdir()
        (self.tmp / "test").mkdir()
        (self.tmp / "harness/assert.js").write_text(ASSERT)
        (self.tmp / "harness/sta.js").write_text(STA)
        (self.tmp / "harness/doneprintHandle.js").write_text(DONE)
        (self.tmp / "harness/throws.js").write_text("throw new Test262Error('preload');\n")
        (self.tmp / "harness/defs.js").write_text("var fromInclude = 7;\n")

    def write(self, name, body, **kw):
        p = self.tmp / "test" / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes((meta(**kw) + body).encode())
        return "test/" + name

    def run_case(self, name, body, awk, timeout=None, **kw):
        path = self.write(name, body, **kw)
        eng = Engine(awk, self.tmp, timeout or self.timeout)
        return [(s.mode, *eng(s)) for s in sc.scenarios(self.tmp, [path])]

    def verdicts(self, *a, **k):
        return [r[1] for r in self.run_case(*a, **k)]


class RunnerTests(Base, unittest.TestCase):
    def each(self):
        for a in AWKS:
            with self.subTest(awk=a):
                yield a

    def test_awk_available(self):
        self.assertTrue(AWKS)

    def test_positive_both_modes(self):
        for a in self.each():
            r = self.run_case("p.js", "assert.sameValue(1 + 1, 2);\n", a)
            self.assertEqual([x[:2] for x in r], [("sloppy", "PASS"), ("strict", "PASS")])

    def test_positive_failure(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts("f.js", "assert.sameValue(1, 2);\n", a)), {"FAIL"})

    def test_strict_prefix_applies(self):
        body = "assert.sameValue((function () { return this; })() === undefined, STRICT);\n"
        for a in self.each():
            for mode, v, _ in self.run_case("s.js", "var STRICT = false;\n" + body, a):
                self.assertEqual(v, "PASS" if mode == "sloppy" else "FAIL", mode)

    def test_negative_matching_phase_and_type(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "n.js", "var 1x;\n", a,
                negative={"phase": "parse", "type": "SyntaxError"})), {"PASS"})

    def test_negative_runtime_match(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "nr.js", "throw new Test262Error('x');\n", a,
                negative={"phase": "runtime", "type": "Test262Error"})), {"PASS"})

    def test_wrong_phase(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "wp.js", "throw new SyntaxError('late');\n", a,
                negative={"phase": "parse", "type": "SyntaxError"})), {"FAIL"})

    def test_wrong_constructor(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "wc.js", "throw new TypeError('x');\n", a,
                negative={"phase": "runtime", "type": "RangeError"})), {"FAIL"})

    def test_missing_negative_throw(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "mt.js", "var ok = 1;\n", a,
                negative={"phase": "runtime", "type": "Test262Error"})), {"FAIL"})

    def test_preload_exception_not_negative_match(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "pl.js", "var ok = 1;\n", a, includes=["throws.js"],
                negative={"phase": "runtime", "type": "Test262Error"})), {"FAIL"})

    def test_preload_exception_fails_positive(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "pl2.js", "var ok = 1;\n", a, includes=["throws.js"])), {"FAIL"})

    def test_includes_are_visible(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "inc.js", "assert.sameValue(fromInclude, 7);\n", a, includes=["defs.js"])), {"PASS"})

    def test_stdout_resembling_diagnostic(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "out.js", "print('Uncaught SyntaxError: fake'); print('Test262:AsyncTestFailure:x');\n", a)),
                {"PASS"})
            self.assertEqual(set(self.verdicts(
                "out2.js", "print('SyntaxError');\n", a,
                negative={"phase": "parse", "type": "SyntaxError"})), {"FAIL"})

    def test_async_completion(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "ac.js", "Promise.resolve().then(function () { $DONE(); });\n", a, flags=["async"])), {"PASS"})

    def test_async_failure(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "af.js", "Promise.resolve().then(function () { $DONE('boom'); });\n", a,
                flags=["async"])), {"FAIL"})

    def test_async_no_completion_fails(self):
        for a in self.each():
            self.assertEqual(set(self.verdicts("an.js", "var x = 1;\n", a, flags=["async"])), {"FAIL"})

    def test_async_fake_marker_in_stdout_text(self):
        # a marker embedded in a longer line is not the completion marker
        for a in self.each():
            self.assertEqual(set(self.verdicts(
                "am.js", "print('x Test262:AsyncTestComplete y');\n", a, flags=["async"])), {"FAIL"})

    def test_timeout(self):
        for a in self.each():
            r = self.run_case("to.js", "for (;;) {}\n", a, timeout=2, flags=["async"])
            self.assertEqual({x[1] for x in r}, {"TIMEOUT"})

    def test_module_and_raw_module(self):
        for a in self.each():
            r = self.run_case("m.js", "assert.sameValue(this, undefined);\n", a, flags=["module"])
            self.assertEqual([x[:2] for x in r], [("module", "PASS")])
            r = self.run_case("rm.js", "if (typeof assert !== 'undefined') throw 1;\nif (this !== undefined) throw 2;\n",
                              a, flags=["module", "raw"])
            self.assertEqual([x[:2] for x in r], [("raw-module", "PASS")])

    def test_raw_not_transformed(self):
        for a in self.each():
            r = self.run_case("raw.js", "if (typeof assert !== 'undefined') throw 1;\nvar s = (function(){return this;})();\n"
                              "if (s === undefined) throw 2;\n", a, flags=["raw"])
            self.assertEqual([x[:2] for x in r], [("raw", "PASS")])

    def test_module_fixture_import(self):
        for a in self.each():
            self.write("dep_FIXTURE.js", "export var v = 5;\n")
            r = self.run_case("mi.js", "import { v } from './dep_FIXTURE.js';\nassert.sameValue(v, 5);\n",
                              a, flags=["module"])
            self.assertEqual([x[1] for x in r], ["PASS"])

    def test_missing_module_fixture(self):
        for a in self.each():
            body = "import './absent_FIXTURE.js';\n"
            self.assertEqual(self.verdicts("mf.js", body, a, flags=["module"]), ["FAIL"])
            # a missing file is infrastructure/resolution failure, never a parse SyntaxError
            self.assertEqual(self.verdicts(
                "mf2.js", body, a, flags=["module"],
                negative={"phase": "parse", "type": "SyntaxError"}), ["FAIL"])

    def test_fresh_realm_per_scenario(self):
        body = ("assert.sameValue(typeof leaked, 'undefined');\n"
                "globalThis.leaked = 1; Object.prototype.polluted = 1;\n")
        for a in self.each():
            self.assertEqual(set(self.verdicts("fr.js", body, a)), {"PASS"})
            self.assertEqual(set(self.verdicts("fr2.js", "assert.sameValue({}.polluted, undefined);\n", a)),
                             {"PASS"})


class SkipTests(Base, unittest.TestCase):
    """Disabled capabilities produce named SKIPs without launching an engine."""
    CASES = {
        "intl": dict(path="test/intl402/x.js", kw={}),
        "intl-feature": dict(path="test/built-ins/x.js", kw=dict(features=["Intl.Segmenter"]), name="intl"),
        "agents": dict(path="test/built-ins/a.js", kw=dict(includes=["atomicsHelper.js"])),
        "agents-flag": dict(path="test/built-ins/b.js", kw=dict(flags=["CanBlockIsFalse"]), name="agents"),
        "gc": dict(path="test/built-ins/g.js", kw=dict(features=["host-gc-required"])),
        "html-dda": dict(path="test/built-ins/h.js", kw=dict(features=["IsHTMLDDA"])),
        "module-source": dict(path="test/built-ins/m.js",
                              kw=dict(features=["source-phase-imports-module-source"])),
    }

    def plan(self, spec):
        (self.tmp / "harness/atomicsHelper.js").write_text("")
        p = self.tmp / spec["path"]
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes((meta(**spec["kw"]) + "throw 1;\n").encode())
        return list(sc.scenarios(self.tmp, [spec["path"]]))

    def test_named_skip_without_engine(self):
        def boom(case):
            raise AssertionError("engine launched")
        for key, spec in self.CASES.items():
            with self.subTest(key=key):
                cases = self.plan(spec)
                want = spec.get("name", key)
                self.assertEqual(cases[0].required, frozenset({want}))
                buf = io.StringIO()
                with contextlib.redirect_stdout(buf):
                    rc = test262.run(cases, boom)
                self.assertEqual(rc, 0)
                self.assertIn(f"SKIP\t{spec['path']}\t{cases[0].mode}\t{want}", buf.getvalue())
                self.assertIn(f"passed=0 failed=0 skipped={len(cases)}", buf.getvalue())

    def test_independent_switches(self):
        p = self.tmp / "test/intl402/multi.js"
        p.parent.mkdir(parents=True)
        p.write_bytes((meta(features=["IsHTMLDDA", "host-gc-required"]) + "\n").encode())
        (case,) = [c for c in sc.scenarios(self.tmp, ["test/intl402/multi.js"]) if c.mode == "sloppy"]
        self.assertEqual(case.required, {"intl", "html-dda", "gc"})
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            test262.run([case], lambda c: self.fail("launched"))
        self.assertIn("gc,html-dda,intl", buf.getvalue())

    def test_enabling_unavailable_is_not_skip(self):
        import subprocess
        for h in ("intl", "all"):
            r = subprocess.run([sys.executable, "tools/test262.py", "--awk", "mawk", "--host", h, "--list"],
                               capture_output=True, text=True)
            self.assertNotEqual(r.returncode, 0, h)
            self.assertNotIn("SKIP", r.stdout)

    def test_empty_selection_fails(self):
        with self.assertRaises(ValueError):
            test262.run([])


if __name__ == "__main__":
    unittest.main()
