# js.awk

`js.awk` is a JavaScript (ECMAScript) interpreter implemented in POSIX AWK.

The runtime is pure AWK: it runs directly under `mawk` and `gawk --posix`
without GNU extensions, a C++ helper, ICU, or an external host process. The
generated table data and the `js.awk` bundle are committed to the repository;
building and running the engine requires only AWK.

## Status

Validated against pinned Test262 commit
`3bdf15a6e251c469fea90cc613486b84272785a7`.

Default profile (`--host none`), both `mawk` and `gawk --posix`:

| AWK | planned | passed | failed | skipped |
|---|---:|---:|---:|---:|
| gawk | 103,972 | 96,521 | 0 | 7,451 |
| mawk | 103,972 | 96,521 | 0 | 7,451 |

The 7,451 skipped scenarios require optional host capabilities that are
explicitly out of scope for the current profile (based on the request to skip
host-dependent areas):

| Capability | Skipped scenarios | Area |
|---|---:|---|
| `intl` | 6,892 | `Intl` / ECMA-402 behavior |
| `agents` | 242 | Multiple agents, `Atomics.wait`, `$262.agent` |
| `module-source` | 205 | Source-phase imports and `<module source>` |
| `html-dda` | 84 | `[[IsHTMLDDA]]` objects |
| `gc` | 28 | Forced collection through `$262.gc()` |

`module-source` is mostly syntax coverage: if its skip is lifted, 200 of 205
scenarios pass on both AWKs (the remaining 5 require host module-source
fixtures). The other skipped areas are not implemented as optional host
profiles.

## Requirements

- Linux or another POSIX environment with `/dev/null`
- GNU Make
- `mawk` (tested with 1.3.4) and `gawk` (tested with 5.2.1, invoked with
  `--posix`)
- Python 3 and PyYAML for the Test262 runner and regression tests
- Git and curl for fetching Test262
- `LC_ALL=C` for all engine runs. `gawk --posix` produces wrong Unicode
  character lengths in a UTF-8 locale, so the engine fails fast with
  `LC_ALL=C is required` when the locale is wrong.

`TZ=UTC` is used by the Test262 runner.

## Build

```sh
make js.awk
```

`make js.awk` only concatenates the POSIX AWK sources in `src/` into the root
`js.awk` and appends `LICENSE` as an AWK comment block. It performs no network
access, C++ compilation, or data generation. `make` (or `make all`) is
equivalent.

## Standalone usage

```sh
LC_ALL=C mawk -f js.awk script.js
LC_ALL=C gawk --posix -f js.awk script.js
printf '%s' 'print(6 * 7);' | LC_ALL=C mawk -f js.awk
```

Omitting the file reads the script from stdin. Only `print` output goes to
stdout. Normal completion exits 0; an uncaught JavaScript exception exits 1
with a location/phase diagnostic on stderr; usage, I/O, and internal errors
exit 2.

`JS_AWK_HOST` defaults to `none`. Other values are rejected because this tree
has no optional host profiles:

```sh
LC_ALL=C JS_AWK_HOST=none mawk -f js.awk script.js
```

## Test262

Fetch and validate the exact pinned checkout:

```sh
make suite
```

Inventory only (does not launch the engine):

```sh
/usr/bin/python3 -B tools/test262.py --awk mawk --list | tail -1
/usr/bin/python3 -B tools/test262.py --awk gawk --list | tail -1
```

Expected summary:

```text
planned=103972 selected=96521 skipped=7451
```

Run selected paths or directories, for example:

```sh
/usr/bin/python3 -B tools/test262.py --awk mawk \
  test/language/expressions/logical-and/tco-right.js

/usr/bin/python3 -B tools/test262.py --awk gawk \
  test/built-ins/String/prototype/normalize
```

Run the full default profile (no paths) for each AWK:

```sh
/usr/bin/python3 -B tools/test262.py --awk mawk
/usr/bin/python3 -B tools/test262.py --awk gawk
```

`--host` currently accepts only `none`.

## Regression tests

The runner metadata tests use the pinned Test262 checkout, so fetch it first:

```sh
make suite
/usr/bin/python3 -B -m unittest discover -s tests -v
```

The tests exercise the standalone CLI, raw source bytes (NUL, BOM, CR),
directory arguments, bare filenames, module path errors, the locale guard, and
the Test262 runner protocol against both AWKs.

## Continuous integration

`.github/workflows/ci.yml` runs on pushes, pull requests, and manual dispatch:

- builds `js.awk` and verifies it matches the committed bundle
- runs the regression tests
- fetches the pinned Test262 checkout
- checks the inventory counts for both AWKs
- runs focused conformance cases on `mawk` and `gawk --posix`

## Architecture

- `src/main.awk`, `src/io.awk`: entry point, manifest/diagnostic protocol,
  byte tables, pure-AWK raw file reading (`RS="\001"` plus `getline`), and
  directory detection.
- `src/services.awk`: in-process service boundary formerly occupied by a host
  helper. Implements Unicode, timezone, clock, and file requests in AWK.
- `src/lex.awk`, `src/parse.awk`, `src/moduleparse.awk`, `src/compile.awk`:
  lexer, parsers, early errors, and bytecode generation.
- `src/vm.awk`, `src/iteration.awk`, `src/class.awk`, `src/statement.awk`,
  `src/module.awk`, `src/promise.awk`, `src/disposal.awk`: execution engine,
  modules, promises, generators/async, classes, and resource disposal.
- `src/object.awk`, `src/collection.awk`, `src/sequence.awk`,
  `src/regexp.awk`, `src/buffer.awk`, `src/date.awk`, `src/temporal.awk`,
  `src/library.awk`, `src/builtins.awk`, `src/value.awk`,
  `src/number.awk`, `src/bigint.awk`: standard library and value semantics.
- `src/unicode.awk`, `src/data_ucd.awk`: Unicode 17 identifier ranges,
  RegExp properties, case conversion/closure, normalization
  (NFC/NFD/NFKC/NFKD), and canonical-equivalence collation.
- `src/timezone.awk`, `src/data_tz.awk`: IANA tzdata (2026c) transitions,
  aliases, POSIX footer rules, and former/latter local offsets.
- `src/gc.awk`: tracing garbage collector.
- `tools/test262.py`, `tools/scenarios.py`, `tools/suite.py`,
  `tools/engine.py`: Test262 orchestration, metadata planning, and
  per-scenario runner. Python is used only as orchestration; JavaScript
  execution is entirely AWK.

### Data generators

The generated AWK tables are committed. Rebuilding them is optional and is not
part of `make js.awk`:

```sh
/usr/bin/python3 -B tools/gen_ucd_awk.py   # UCD 17, uses .deps/ucd17 + pinned SHA-256
/usr/bin/python3 -B tools/gen_tz_awk.py    # IANA tzdata, reads system /usr/share/zoneinfo
```

The generator scripts are development tools only; the runtime never invokes
Python or reads external data files.

## License

This project is licensed under the BSD Zero Clause License (0BSD); see
`LICENSE`. `make js.awk` appends the license text to the generated `js.awk`
bundle as AWK comments.

## Runtime assumptions and limitations

- Execution requires `LC_ALL=C`; see above.
- The clock uses POSIX `srand()` with no arguments to obtain whole seconds,
  plus a logical counter for within-second ordering. `SLEEP` advances logical
  time rather than blocking; there is no real-time sleep. Infinite
  `Atomics.wait` is rejected as unsupported rather than hanging.
- Timezone behavior is derived from embedded tzdata tables and includes POSIX
  footer evaluation beyond the last stored transition.
- The optional host capability groups listed under Status are not enabled by
  default. In particular, full `Intl`, multi-agent `Atomics`, forced-GC host
  hooks, `IsHTMLDDA`, and host `<module source>` resolution are outside the
  current configured profile.
