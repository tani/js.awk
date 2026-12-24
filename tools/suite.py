"""Acquire and validate the exact inputs consumed by the Test262 runner."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

PIN = '3bdf15a6e251c469fea90cc613486b84272785a7'
ROOT = Path('.deps/test262').absolute()


def git(root, *args):
    return subprocess.check_output(['git', '-C', root, *args])


def fetch():
    if not ROOT.exists():
        ROOT.parent.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(dir=ROOT.parent) as tmp:
            repo = Path(tmp, 'checkout')
            git(tmp, 'init', '-q', repo)
            git(repo, 'config', 'core.autocrlf', 'false')
            git(repo, 'fetch', '--depth=1', 'https://github.com/tc39/test262.git', PIN)
            git(repo, 'checkout', '--quiet', '--detach', PIN)
            repo.rename(ROOT)


def entries():
    if not (ROOT / '.git').exists() or git(ROOT, 'rev-parse', 'HEAD').strip().decode() != PIN:
        raise ValueError(f'{ROOT} must be a clean checkout of {PIN}; run make suite')
    prefixes = ('test', 'harness', 'tools/packaging')
    if git(ROOT, 'ls-files', '--others', '--', *prefixes):
        raise ValueError('unexpected files in suite inputs')
    tree = git(ROOT, 'ls-tree', '-rz', PIN, '--', *prefixes)
    for record in tree.rstrip(b'\0').split(b'\0'):
        info, name = record.split(b'\t', 1)
        path = ROOT / os.fsdecode(name)
        # Compare bytes, not the index stat cache or a filtered Git diff.
        data = path.read_bytes()
        blob = hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()
        if path.is_symlink() or blob != info.split()[2].decode():
            raise ValueError(f'modified suite input: {path}')
        if name.startswith(b'test/') and '_FIXTURE' not in path.name:
            yield os.fsdecode(name)


if __name__ == '__main__':
    fetch()
    print(PIN, sum(1 for _ in entries()), 'entries')
