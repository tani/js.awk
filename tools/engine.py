"""Execute one Test262 scenario in a fresh js.awk process and judge its protocol records."""
from __future__ import annotations

import os
from pathlib import Path
import resource
import shutil
import signal
import subprocess
import tempfile
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from scenarios import Scenario

PROJECT = Path(__file__).resolve().parent.parent
PHASES = frozenset({'parse', 'resolution', 'runtime'})
ASYNC_DONE = 'Test262:AsyncTestComplete'
ASYNC_FAIL = 'Test262:AsyncTestFailure'
TAIL = 400


class ProtocolError(Exception):
    """The engine's result or event stream violated the runner protocol."""


def _line(text: str, limit: int = TAIL) -> str:
    """One-line, tab-free rendering for the verdict table; keeps the end (where errors are)."""
    text = text.strip()
    clipped = len(text) > limit
    text = text[-limit:].replace('\t', ' ').replace('\r', '\\r').replace('\n', ' | ')
    return '...' + text if clipped else text


def _decode(hexstr: str, what: str) -> str:
    try:
        if not hexstr.isascii() or any(c not in '0123456789abcdefABCDEF' for c in hexstr):
            raise ValueError('not hexadecimal')
        raw = bytes.fromhex(hexstr)
        if len(raw) % 2:
            raise ValueError('odd byte count')
        return raw.decode('utf-16-be', 'surrogatepass')
    except ValueError as exc:
        raise ProtocolError(f'malformed {what} {hexstr!r}: {exc}') from None


def _read(path: Path) -> bytes | None:
    try:
        return path.read_bytes()
    except FileNotFoundError:
        return None


def _tail(path: Path) -> str:
    with path.open('rb') as stream:
        stream.seek(max(0, os.fstat(stream.fileno()).st_size - TAIL * 4))
        return _line(stream.read().decode('utf-8', 'replace'))


def parse_result(data: bytes | None):
    """Return ('OK',), ('THROW', phase, name) or ('ERROR', message)."""
    if data is None:
        raise ProtocolError('no result record')
    if not data.endswith(b'\n') or data.count(b'\n') != 1:
        raise ProtocolError(f'result must be exactly one newline-terminated record: {data[:TAIL]!r}')
    fields = data[:-1].decode('utf-8', 'replace').split('\t')
    kind = fields[0]
    if kind == 'OK' and len(fields) == 1:
        return ('OK',)
    if kind == 'THROW' and len(fields) == 3:
        if fields[1] not in PHASES:
            raise ProtocolError(f'unknown THROW phase {fields[1]!r}')
        return ('THROW', fields[1], _decode(fields[2], 'constructor name'))
    if kind == 'ERROR' and len(fields) >= 2:
        return ('ERROR', '\t'.join(fields[1:]))
    raise ProtocolError(f'malformed result record {data[:TAIL]!r}')


def parse_events(data: bytes | None) -> list[str]:
    """Decode the print events; a missing file means no prints."""
    if not data:
        return []
    if not data.endswith(b'\n'):
        raise ProtocolError('unterminated event record')
    text = data[:-1].decode('ascii', 'replace')
    return [_decode(h, 'print event') for h in text.split('\n')]


class Engine:
    def __init__(self, awk: str, root: Path, timeout: float = 900, *, project: Path = PROJECT):
        self.awk = awk
        self.root = Path(os.path.abspath(root))
        self.timeout = timeout
        self.project = Path(project)

    def _command(self) -> list[str]:
        cmd = [self.awk]
        if os.path.basename(self.awk) == 'gawk':
            cmd.append('--posix')
        return [*cmd, '-f', str(self.project / 'js.awk')]

    def _manifest(self, case: Scenario) -> bytes:
        def hexpath(rel: str) -> str:
            return os.fsencode(self.root / rel).hex()
        goal = 'module' if case.mode in ('module', 'raw-module') else 'script'
        rows = [('ENTRY', hexpath(case.path)), ('GOAL', goal),
                ('STRICT', '1' if case.mode == 'strict' else '0')]
        rows += [('PRELOAD', hexpath(p)) for p in case.preloads]
        return ''.join('\t'.join(r) + '\n' for r in rows).encode('ascii')

    def __call__(self, case: Scenario) -> tuple[str, str]:
        tmp = Path(tempfile.mkdtemp(prefix='js262-'))
        try:
            return self._run(case, tmp)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def _run(self, case: Scenario, tmp: Path) -> tuple[str, str]:
        manifest, result, events = tmp / 'manifest', tmp / 'result', tmp / 'events'
        manifest.write_bytes(self._manifest(case))
        env = dict(os.environ, LC_ALL='C', TZ='UTC',
                   PATH=f'{self.project / "build"}{os.pathsep}{os.environ.get("PATH", "")}',
                   JS262_MANIFEST=str(manifest), JS262_RESULT=str(result), JS262_EVENTS=str(events))
        env.pop('JS_AWK_HOST', None)
        with open(tmp / 'stdout', 'wb') as out, open(tmp / 'stderr', 'wb') as err:
            try:
                proc = subprocess.Popen(self._command(), cwd=self.project, env=env, shell=False,
                                        stdin=subprocess.DEVNULL, stdout=out, stderr=err,
                                        start_new_session=True)
            except OSError as exc:
                raise ValueError(f'cannot launch {self.awk}: {exc}') from exc
            timed_out = False
            try:
                # Isolate runaway allocations and output as well as CPU loops.
                # Never raise a stricter inherited limit. A limit hit is a failure.
                for kind, cap in ((resource.RLIMIT_AS, 6 << 30), (resource.RLIMIT_FSIZE, 64 << 20)):
                    soft, hard = resource.prlimit(proc.pid, kind)
                    if soft == resource.RLIM_INFINITY or soft > cap:
                        resource.prlimit(proc.pid, kind, (cap, hard))
                proc.wait(self.timeout)
            except subprocess.TimeoutExpired:
                timed_out = True
            finally:
                # The whole group (engine, host helper) dies on timeout and on stray survivors.
                try:
                    os.killpg(proc.pid, signal.SIGTERM)
                    proc.wait(timeout=0.2)
                except (ProcessLookupError, subprocess.TimeoutExpired):
                    pass
                try:
                    os.killpg(proc.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                proc.wait()
        stderr = _tail(tmp / 'stderr')
        stdout = _tail(tmp / 'stdout')
        if timed_out:
            return 'TIMEOUT', f'no completion within {self.timeout:g}s' + (f'; stderr: {stderr}' if stderr else '')
        try:
            verdict = self._judge(case, proc.returncode, result, events)
        except ProtocolError as exc:
            verdict = f'protocol: {exc}'
        if verdict is None:
            return 'PASS', ''
        detail = f'exit {proc.returncode}' if proc.returncode >= 0 else f'signal {-proc.returncode}'
        extra = ''.join(f'; {k}: {v}' for k, v in (('stderr', stderr), ('stdout', stdout)) if v)
        return 'FAIL', f'{verdict} ({detail}){extra}'

    @staticmethod
    def _judge(case: Scenario, code: int, result: Path, events: Path) -> str | None:
        record = parse_result(_read(result))
        expected_code = {'OK': 0, 'THROW': 1, 'ERROR': 2}[record[0]]
        if record[0] == 'ERROR':
            return f'engine error: {record[1]}'
        if code != expected_code:
            return f'exit status {code} contradicts {record[0]} record'
        if case.negative is not None:
            phase, name = case.negative
            if record[0] == 'OK':
                return f'expected {phase} {name}, but completed normally'
            if record[1:] != (phase, name):
                return f'expected {phase} {name}, got {record[1]} {record[2]}'
            return None
        if record[0] == 'THROW':
            return f'unexpected {record[2]} during {record[1]}'
        if case.asynchronous:
            prints = parse_events(_read(events))
            failures = [p for p in prints if p.startswith(ASYNC_FAIL)]
            if failures:
                return f'async failure: {failures[0]}'
            done = prints.count(ASYNC_DONE)
            if done != 1:
                return f'expected one {ASYNC_DONE} print, saw {done}'
        return None
