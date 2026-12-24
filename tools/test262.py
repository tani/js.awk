#!/usr/bin/python3
"""Run or inventory the pinned Test262 suite from the project root."""
import argparse
from collections import Counter, deque
from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import PurePosixPath
import subprocess
import sys

from scenarios import scenarios
from suite import PIN, ROOT, entries


def select(paths):
    inventory = list(entries())
    if not paths:
        return inventory
    selected = set()
    for raw in paths:
        path = PurePosixPath(raw)
        if path.is_absolute() or '..' in path.parts:
            raise ValueError(f'not a suite-relative path: {raw}')
        prefix = str(path) + '/'
        matches = {p for p in inventory if p == str(path) or p.startswith(prefix)}
        if not matches:
            raise ValueError(f'no tests at {raw}')
        selected.update(matches)
    return [p for p in inventory if p in selected]


def verdicts(cases, execute):
    for case in cases:
        if case.required:
            yield case, ('SKIP', ','.join(sorted(case.required)))
        elif execute is None:
            yield case, ('SELECT', '')
        else:
            yield case, execute(case)


def parallel(cases, engine, workers):
    # A bounded queue limits retained diagnostics and preserves inventory order.
    with ThreadPoolExecutor(max_workers=workers) as pool:
        pending = deque()
        for case, result in verdicts(cases, lambda c: pool.submit(engine, c)):
            pending.append((case, result))
            if len(pending) >= workers * 2:
                first, job = pending.popleft()
                yield first, job if first.required else job.result()
        for first, job in pending:
            yield first, job if first.required else job.result()


def run(cases, execute=None, workers=1):
    counts = Counter()
    rows = (parallel(cases, execute, workers) if execute and workers > 1
            else verdicts(cases, execute))
    for case, (verdict, reason) in rows:
        counts[verdict] += 1
        print(verdict, case.path, case.mode, reason, sep='\t')
    if not counts:
        raise ValueError('empty selection')
    result = (f'selected={counts["SELECT"]}' if execute is None else
              f'passed={counts["PASS"]} failed={counts["FAIL"] + counts["TIMEOUT"]}')
    print(f'planned={counts.total()} {result} skipped={counts["SKIP"]}')
    return int(bool(counts['FAIL'] or counts['TIMEOUT']))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--awk', required=True, choices=['mawk', 'gawk'])
    parser.add_argument('--host', choices=['none'], default='none')
    parser.add_argument('--list', action='store_true')
    parser.add_argument('paths', nargs='*')
    args = parser.parse_args()
    paths = select(args.paths)
    cases = list(scenarios(ROOT, paths))
    print(f'test262={PIN} entries={len(paths)}')
    if args.list:
        return run(cases)
    from engine import Engine
    return run(cases, Engine(args.awk, ROOT), min(20, len(os.sched_getaffinity(0))))


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        sys.exit(f'Setup error: {exc}')
