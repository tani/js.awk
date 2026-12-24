"""Test262 metadata extraction and scenario planning (orchestration only)."""
from __future__ import annotations

from functools import cache
from runpy import run_path
from dataclasses import dataclass
from pathlib import Path, PurePosixPath
from typing import Iterator

import yaml

from suite import ROOT
FLAGS = frozenset({"onlyStrict", "noStrict", "module", "raw", "async", "generated",
                   "non-deterministic", "CanBlockIsFalse", "CanBlockIsTrue"})
PHASES = frozenset({"parse", "resolution", "runtime"})


@cache
def _findattrs():
    return run_path(str(ROOT / "tools/packaging/parseTestRecord.py"))["findAttrs"]


@dataclass(frozen=True)
class Scenario:
    path: str
    mode: str
    preloads: tuple[str, ...]
    required: frozenset[str]
    block: bool
    asynchronous: bool
    negative: tuple[str, str] | None


def _strlist(meta: dict, key: str, path: str) -> list[str]:
    v = meta.get(key, [])
    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
        raise ValueError(f"{path}: {key} must be a list of strings")
    return v


def _relpath(p: str, what: str) -> str:
    q = PurePosixPath(p)
    if not p or q.is_absolute() or ".." in q.parts or "\\" in p or "\0" in p:
        raise ValueError(f"invalid {what}: {p!r}")
    return q.as_posix()


def _required(path: str, features: list[str], includes: list[str], flags: set[str]) -> frozenset[str]:
    req = set()
    if (path.startswith(("test/intl402/", "test/staging/intl402/"))
            or any(f.startswith("Intl.") for f in features) or "intl-normative-optional" in features):
        req.add("intl")
    if "atomicsHelper.js" in includes or flags & {"CanBlockIsTrue", "CanBlockIsFalse"}:
        req.add("agents")
    if "host-gc-required" in features:
        req.add("gc")
    if "IsHTMLDDA" in features:
        req.add("html-dda")
    if "source-phase-imports-module-source" in features:
        req.add("module-source")
    return frozenset(req)


def _plan(root: Path, path: str) -> Iterator[Scenario]:
    path = _relpath(path, "path")
    file = root / path
    try:
        src = file.read_bytes().decode("utf-8", errors="replace")
    except OSError as e:
        raise ValueError(f"{path}: {e.strerror}") from e
    match = _findattrs()(src)
    if not match or not match[1]:
        raise ValueError(f"{path}: missing frontmatter")
    try:
        meta = yaml.safe_load(match[1])
    except yaml.YAMLError as e:
        raise ValueError(f"{path}: invalid YAML: {e}") from e
    if not isinstance(meta, dict):
        raise ValueError(f"{path}: frontmatter is not a mapping")

    flag_list = _strlist(meta, "flags", path)
    flags = set(flag_list)
    if len(flags) != len(flag_list) or not flags <= FLAGS:
        bad = sorted(flags - FLAGS) or ["duplicate"]
        raise ValueError(f"{path}: unrecognized flags {bad}")
    if "onlyStrict" in flags and "noStrict" in flags:
        raise ValueError(f"{path}: onlyStrict conflicts with noStrict")
    if {"CanBlockIsTrue", "CanBlockIsFalse"} <= flags:
        raise ValueError(f"{path}: conflicting CanBlockIs flags")
    if flags & {"module", "raw"} and flags & {"onlyStrict", "noStrict"}:
        raise ValueError(f"{path}: strictness flag with module/raw")
    includes = _strlist(meta, "includes", path)
    features = _strlist(meta, "features", path)

    negative = None
    neg = meta.get("negative")
    if neg is not None:
        if (not isinstance(neg, dict) or set(neg) != {"phase", "type"}
                or not all(isinstance(neg[k], str) for k in neg) or neg["phase"] not in PHASES):
            raise ValueError(f"{path}: invalid negative")
        negative = (neg["phase"], neg["type"])

    is_async = "async" in flags
    raw = "raw" in flags
    if raw:
        preloads: tuple[str, ...] = ()
    else:
        names = ["assert.js", "sta.js"] + (["doneprintHandle.js"] if is_async else []) + includes
        preloads = tuple("harness/" + _relpath(n, "include") for n in names)
        for p in preloads:
            if not (root / p).is_file():
                raise ValueError(f"{path}: missing harness file {p}")

    if "module" in flags:
        modes = ["raw-module" if raw else "module"]
    elif raw:
        modes = ["raw"]
    elif "onlyStrict" in flags:
        modes = ["strict"]
    elif "noStrict" in flags:
        modes = ["sloppy"]
    else:
        modes = ["sloppy", "strict"]
    required = _required(path, features, includes, flags)
    block = "CanBlockIsFalse" not in flags
    for m in modes:
        yield Scenario(path, m, preloads, required, block, is_async, negative)


def scenarios(root: Path, paths: list[str]) -> Iterator[Scenario]:
    for p in paths:
        yield from _plan(root, p)
