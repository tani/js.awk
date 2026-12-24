"""Black-box tests of script input and the standalone exit-status contract."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


class Standalone(unittest.TestCase):
    def check_script(self, source, output=b'', status=0, phase=None, args=(), profile='none'):
        env = dict(os.environ, LC_ALL='C', TZ='UTC', JS_AWK_HOST=profile,
                   PATH=f'{Path.cwd()}/build:{os.environ["PATH"]}')
        for cmd in (['mawk'], ['gawk', '--posix']):
            with self.subTest(awk=cmd[0], source=source):
                run = subprocess.run([*cmd, '-f', 'js.awk', *args], env=env, input=source,
                                     capture_output=True, timeout=10)
                self.assertEqual(run.returncode, status, run.stderr)
                self.assertEqual(run.stdout, output, run.stderr)
                if phase:
                    self.assertIn(phase, run.stderr)
                if status == 0:
                    self.assertEqual(run.stderr, b'')

    def test_short_circuit(self):
        self.check_script(b'let n=0; false && ++n; print(n + 42);', b'42\n')

    def test_early_error_before_effects(self):
        self.check_script(b'print(1); let x; let x;', status=1, phase=b'parse')

    def test_runtime_error(self):
        self.check_script(b'print(1); throw new Error("stop");', b'1\n', 1, b'runtime')

    def test_empty(self):
        self.check_script(b'')

    def test_strings_and_signed_zero(self):
        self.check_script('print("😀".length); print(Object.is(-0, 0));'.encode(), b'2\nfalse\n')

    def test_raw_bytes(self):
        self.check_script(b'#!js\rprint("a\x00b".length);\r\n', b'3\n')
        self.check_script(b'\xef\xbb\xbfprint("x");', b'x\n')

    def test_literal_filename_and_missing_file(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d) / "a=b space ' $&.js"
            self.check_script(b'', status=2, args=[path])
            path.write_bytes(b'print(42);')
            self.check_script(b'', b'42\n', args=[path])

    def test_no_optional_hosts(self):
        self.check_script(b'print(typeof Intl);', b'undefined\n')
        self.check_script(b'print(1);', status=2, profile='typo')
