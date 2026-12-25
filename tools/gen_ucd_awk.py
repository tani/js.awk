#!/usr/bin/python3
"""Generate src/data_ucd.awk from the pinned Unicode 17.0.0 UCD inputs.

The generator is a development tool only.  It never touches the network: every
input must already exist under .deps/ucd17 with the expected SHA-256.  The
generated AWK file is committed and is the only Unicode data used at runtime.
"""
from pathlib import Path
import hashlib
import sys

ROOT = Path(__file__).resolve().parent.parent
UCD = ROOT / '.deps/ucd17'
OUT = ROOT / 'src/data_ucd.awk'
UNICODE_VERSION = '17.0.0'

# url, sha256.  These are the files consumed by the AWK runtime.
FILES = {
    'UnicodeData.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/UnicodeData.txt',
        '2e1efc1dcb59c575eedf5ccae60f95229f706ee6d031835247d843c11d96470c'),
    'SpecialCasing.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/SpecialCasing.txt',
        'efc25faf19de21b92c1194c111c932e03d2a5eaf18194e33f1156e96de4c9588'),
    'CaseFolding.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/CaseFolding.txt',
        'ff8d8fefbf123574205085d6714c36149eb946d717a0c585c27f0f4ef58c4183'),
    'DerivedCoreProperties.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/DerivedCoreProperties.txt',
        '24c7fed1195c482faaefd5c1e7eb821c5ee1fb6de07ecdbaa64b56a99da22c08'),
    'PropList.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/PropList.txt',
        '130dcddcaadaf071008bdfce1e7743e04fdfbc910886f017d9f9ac931d8c64dd'),
    'DerivedNormalizationProps.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/DerivedNormalizationProps.txt',
        '71fd6a206a2c0cdd41feb6b7f656aa31091db45e9cedc926985d718397f9e488'),
    'Scripts.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/Scripts.txt',
        '9f5e50d3abaee7d6ce09480f325c706f485ae3240912527e651954d2d6b035bf'),
    'ScriptExtensions.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/ScriptExtensions.txt',
        'ec2107e58825a1586acee8e0911ce18260394ac8b87e535ca325f1ccbeb06bc6'),
    'PropertyAliases.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/PropertyAliases.txt',
        '4441f573caf952ffece1d7c892e7715bd7136dfc26f96eb6f268bf1e474715fb'),
    'PropertyValueAliases.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/PropertyValueAliases.txt',
        '64e9a5f76f7a1e8b5a47d6a1f9a26522a251208f5276bdfa1559dac7cf2e827a'),
    'extracted/DerivedGeneralCategory.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/extracted/DerivedGeneralCategory.txt',
        'd62e5bab70ca74f099343f71224fa051cb1fdd61a1ab45c0488c44cfc0b6102e'),
    'extracted/DerivedBinaryProperties.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/extracted/DerivedBinaryProperties.txt',
        '13dd09d35a9377e33eb388a01e6581d4bfec6b2685316078c341982fa444071a'),
    'emoji/emoji-data.txt': (
        'https://www.unicode.org/Public/17.0.0/ucd/emoji/emoji-data.txt',
        '2cb2bb9455cda83e8481541ecf5b6dfda66a3bb89efa3fa7c5297eccf607b72b'),
    'emoji/emoji-sequences.txt': (
        'https://www.unicode.org/Public/17.0.0/emoji/emoji-sequences.txt',
        '12cc8267dc33cbd11ed32bcf6fc5dc2ad9c7a77bae1bdfba2f41b1b9b3ead8dd'),
    'emoji/emoji-zwj-sequences.txt': (
        'https://www.unicode.org/Public/17.0.0/emoji/emoji-zwj-sequences.txt',
        '5b25441daed2322b068c5e70cda522946a4f0274df864445a1965a92e5fc5cad'),
}

BINARY_REQUIRED = set('''ASCII_Hex_Digit Alphabetic Bidi_Control Bidi_Mirrored
Case_Ignorable Cased Changes_When_Casefolded Changes_When_Casemapped
Changes_When_Lowercased Changes_When_NFKC_Casefolded Changes_When_Titlecased
Changes_When_Uppercased Dash Default_Ignorable_Code_Point Deprecated Diacritic
Emoji Emoji_Component Emoji_Modifier Emoji_Modifier_Base Emoji_Presentation
Extended_Pictographic Extender Grapheme_Base Grapheme_Extend Hex_Digit
IDS_Binary_Operator IDS_Trinary_Operator ID_Continue ID_Start Ideographic
Join_Control Logical_Order_Exception Lowercase Math Noncharacter_Code_Point
Pattern_Syntax Pattern_White_Space Quotation_Mark Radical Regional_Indicator
Sentence_Terminal Soft_Dotted Terminal_Punctuation Unified_Ideograph Uppercase
Variation_Selector White_Space XID_Continue XID_Start'''.split())


def load(rel):
    path = UCD / rel
    url, sha = FILES[rel]
    if not path.is_file():
        raise SystemExit(f'missing pinned UCD input {path} ({url})')
    data = path.read_bytes()
    got = hashlib.sha256(data).hexdigest()
    if got != sha:
        raise SystemExit(f'SHA-256 mismatch for {path}: got {got}, expected {sha}')
    text = data.decode('utf-8')
    # Most UCD files carry the version in their header; UnicodeData.txt and
    # emoji-data/sequences do not, and are pinned solely by SHA-256 above.
    if not rel.startswith('emoji/') and rel != 'UnicodeData.txt':
        if f'-{UNICODE_VERSION}.txt' not in text[:1000]:
            raise SystemExit(f'{rel} does not look like Unicode {UNICODE_VERSION}')
    return text


def records(text):
    for raw in text.splitlines():
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        fields = [x.strip() for x in line.split(';')]
        if fields[0].startswith('@'):
            continue
        yield fields


def interval(spec):
    if '..' in spec:
        a, b = spec.split('..', 1)
        return int(a, 16), int(b, 16)
    x = int(spec, 16)
    return x, x


def normalize(rs):
    rs = sorted(rs)
    out = []
    for lo, hi in rs:
        if out and lo <= out[-1][1] + 1:
            if hi > out[-1][1]:
                out[-1][1] = hi
        else:
            out.append([lo, hi])
    return [(lo, hi) for lo, hi in out]


def union(rs):
    return normalize([r for part in rs for r in part])


def subtract(a, b):
    b = normalize(b)
    out = []
    j = 0
    for lo, hi in normalize(a):
        cur = lo
        while j < len(b) and b[j][1] < cur:
            j += 1
        k = j
        while k < len(b) and b[k][0] <= hi:
            bl, bh = b[k]
            if bl > cur:
                out.append((cur, min(hi, bl - 1)))
            if bh + 1 > cur:
                cur = bh + 1
            if cur > hi:
                break
            k += 1
        if cur <= hi:
            out.append((cur, hi))
    return normalize(out)


def complement(rs):
    return subtract([(0, 0x10FFFF)], rs)


def format_ranges_decimal(rs):
    return ','.join(f'{lo}-{hi}' for lo, hi in rs)


def format_ranges_hex(rs):
    return ' '.join(f'{lo:x}-{hi:x}' for lo, hi in rs)


def parse_binary_sources():
    props = {}
    for rel in ('PropList.txt', 'DerivedCoreProperties.txt',
                'DerivedNormalizationProps.txt', 'emoji/emoji-data.txt',
                'extracted/DerivedBinaryProperties.txt'):
        for f in records(load(rel)):
            if len(f) < 2:
                continue
            name = f[1]
            if name not in BINARY_REQUIRED:
                continue
            props.setdefault(name, []).append(interval(f[0]))
    missing = BINARY_REQUIRED - set(props)
    if missing:
        raise SystemExit('missing binary properties: ' + ', '.join(sorted(missing)))
    return {k: normalize(v) for k, v in props.items()}


def parse_gc():
    cats = {}
    for f in records(load('extracted/DerivedGeneralCategory.txt')):
        cats.setdefault(f[1], []).append(interval(f[0]))
    cats = {k: normalize(v) for k, v in cats.items()}
    groups = {
        'L': ['Lu', 'Ll', 'Lt', 'Lm', 'Lo'],
        'LC': ['Lu', 'Ll', 'Lt'],
        'M': ['Mn', 'Mc', 'Me'],
        'N': ['Nd', 'Nl', 'No'],
        'P': ['Pc', 'Pd', 'Ps', 'Pe', 'Pi', 'Pf', 'Po'],
        'S': ['Sm', 'Sc', 'Sk', 'So'],
        'Z': ['Zs', 'Zl', 'Zp'],
        'C': ['Cc', 'Cf', 'Cn', 'Co', 'Cs'],
    }
    for g, members in groups.items():
        cats[g] = union([cats.get(m, []) for m in members])
    aliases = {}
    for f in records(load('PropertyValueAliases.txt')):
        if f[0] != 'gc':
            continue
        short = f[1]
        if short not in cats:
            raise SystemExit(f'unknown general category {short}')
        for alias in f[1:]:
            if alias:
                aliases[alias] = cats[short]
    return aliases


def parse_scripts():
    aliases = {}
    for f in records(load('PropertyValueAliases.txt')):
        if f[0] != 'sc':
            continue
        longname = f[2]
        for alias in f[1:]:
            if alias:
                aliases[alias] = longname
    by_long = {}
    for f in records(load('Scripts.txt')):
        by_long.setdefault(f[1], []).append(interval(f[0]))
    by_long = {k: normalize(v) for k, v in by_long.items()}
    if 'Unknown' not in by_long:
        by_long['Unknown'] = complement(union(by_long.values()))
    explicit = {}
    covered = []
    for f in records(load('ScriptExtensions.txt')):
        iv = interval(f[0])
        covered.append(iv)
        for code in f[1].split():
            longname = aliases.get(code)
            if longname is None:
                raise SystemExit(f'unknown script code {code}')
            explicit.setdefault(longname, []).append(iv)
    covered = normalize(covered)
    scx = {}
    for longname in set(aliases.values()) | set(by_long):
        scx[longname] = subtract(by_long.get(longname, []), covered)
    for longname, rs in explicit.items():
        scx.setdefault(longname, [])
        scx[longname] = union([scx[longname], rs])
    out_sc = {}
    out_scx = {}
    for alias, longname in aliases.items():
        out_sc[alias] = by_long.get(longname, [])
        out_scx[alias] = scx.get(longname, by_long.get(longname, []))
    return out_sc, out_scx


def utf16hex(cps):
    out = []
    for cp in cps:
        if cp < 0x10000:
            out.append(f'{cp:04x}')
        else:
            x = cp - 0x10000
            out.append(f'{0xD800 + (x >> 10):04x}{0xDC00 + (x & 1023):04x}')
    return ''.join(out)


def parse_emoji_strings():
    props = {}
    for rel in ('emoji/emoji-sequences.txt', 'emoji/emoji-zwj-sequences.txt'):
        for f in records(load(rel)):
            if len(f) < 2:
                continue
            prop = f[1]
            toks = f[0].split()
            s = props.setdefault(prop, set())
            if len(toks) == 1 and '..' in toks[0]:
                lo, hi = interval(toks[0])
                for cp in range(lo, hi + 1):
                    s.add(utf16hex([cp]))
            else:
                s.add(utf16hex([int(x, 16) for x in toks]))
    rgi = set()
    for prop in ('Basic_Emoji', 'Emoji_Keycap_Sequence', 'RGI_Emoji_Flag_Sequence',
                 'RGI_Emoji_Modifier_Sequence', 'RGI_Emoji_Tag_Sequence',
                 'RGI_Emoji_ZWJ_Sequence'):
        rgi.update(props.get(prop, ()))
    props['RGI_Emoji'] = rgi
    return {k: ','.join(sorted(v)) for k, v in props.items()}


def parse_casing():
    special = {}
    for f in records(load('SpecialCasing.txt')):
        if len(f) < 5 or f[4] not in ('', 'Final_Sigma'):
            continue
        cp = int(f[0], 16)
        lower = [int(x, 16) for x in f[1].split()]
        upper = [int(x, 16) for x in f[3].split()]
        special[cp] = (lower, upper, f[4] == 'Final_Sigma')
    simple = {}
    for raw in load('UnicodeData.txt').splitlines():
        if not raw:
            continue
        f = raw.split(';')
        if len(f) < 15:
            continue
        cp = int(f[0], 16)
        up = int(f[12], 16) if f[12] else 0
        lo = int(f[13], 16) if f[13] else 0
        if up or lo:
            simple[cp] = (up, lo)
    return special, simple


def parse_folding():
    fold = {}
    for f in records(load('CaseFolding.txt')):
        if len(f) < 3 or f[1] not in ('C', 'S'):
            continue
        cp = int(f[0], 16)
        toks = [int(x, 16) for x in f[2].split()]
        if len(toks) != 1:
            raise SystemExit(f'non-simple C/S case folding for {cp:x}')
        fold[cp] = toks[0]
    return fold


def parse_normalization():
    ccc = {}
    decomp = {}          # cp -> (compat_bool, [cps])
    exclusion = set()
    for raw in load('UnicodeData.txt').splitlines():
        if not raw:
            continue
        f = raw.split(';')
        if len(f) < 15:
            continue
        cp = int(f[0], 16)
        name = f[1]
        if name.endswith(', First>') or name.endswith(', Last>'):
            if int(f[3]) != 0 or f[5]:
                raise SystemExit(f'unexpected property on range entry {name}')
            continue
        c = int(f[3])
        if c:
            ccc[cp] = c
        spec = f[5]
        if spec:
            compat = False
            if spec.startswith('<'):
                tag_end = spec.index('>')
                compat = True
                spec = spec[tag_end + 1:].strip()
            toks = [int(x, 16) for x in spec.split()]
            if not toks:
                raise SystemExit(f'empty decomposition for {cp:x}')
            decomp[cp] = (compat, toks)
    for f in records(load('DerivedNormalizationProps.txt')):
        if len(f) >= 2 and f[1] == 'Full_Composition_Exclusion':
            lo, hi = interval(f[0])
            exclusion.update(range(lo, hi + 1))
    comp = {}
    for cp, (compat, toks) in decomp.items():
        if compat:
            continue
        if len(toks) == 2:
            if cp not in exclusion:
                a, b = toks
                if (a, b) in comp:
                    raise SystemExit(f'duplicate composition pair {a:x} {b:x}')
                comp[(a, b)] = cp
        elif cp not in exclusion:
            raise SystemExit(f'non-excluded canonical decomposition of length {len(toks)} at {cp:x}')
    return ccc, decomp, comp, exclusion


def build_closure(mode, special, simple, fold):
    """Return sorted list of classes (each sorted tuple of code points) of size >= 2."""
    groups = {}
    if mode == 1:
        for ch in range(0x110000):
            k = fold.get(ch, ch)
            groups.setdefault(k, []).append(ch)
    else:
        for ch in range(0x10000):
            k = ch
            out = None
            sp = special.get(ch)
            if sp is not None:
                lower, upper, final_sigma = sp
                out = upper if upper else [ch]
            else:
                si = simple.get(ch)
                if si is not None and si[0]:
                    out = [si[0]]
            if out is not None and len(out) == 1 and out[0] <= 0xFFFF:
                o = out[0]
                if not (ch >= 128 and o < 128):
                    k = o
            groups.setdefault(k, []).append(ch)
    classes = []
    for members in groups.values():
        if len(members) >= 2:
            classes.append(tuple(sorted(members)))
    classes.sort()
    return classes


def awk_chunks(data, width=2000):
    if not data:
        return []
    return [data[i:i + width] for i in range(0, len(data), width)]


def emit_blob_func(name, data):
    lines = [f'function {name}(   s) {{']
    chunks = awk_chunks(data)
    if not chunks:
        lines.append('  s = ""')
    else:
        for i, c in enumerate(chunks):
            if '"' in c or '\\' in c or '\n' in c:
                raise SystemExit(f'unsafe character in {name}')
            lines.append(f'  s = s "{c}"')
    lines.append('  return s')
    lines.append('}')
    return '\n'.join(lines) + '\n'


def main():
    binary = parse_binary_sources()
    gc = parse_gc()
    sc, scx = parse_scripts()
    emoji = parse_emoji_strings()
    special, simple = parse_casing()
    fold = parse_folding()
    ccc, decomp, comp, exclusion = parse_normalization()

    # Property range tables, keyed exactly like the former host service.
    aliases = {}
    for f in records(load('PropertyAliases.txt')):
        longname = f[1]
        if longname in binary:
            for alias in f[:2]:
                aliases[alias] = longname

    tables = {}
    def add(key, ranges):
        tables[key] = normalize(ranges)

    add('bin:ASCII', [(0, 0x7F)])
    add('bin:Any', [(0, 0x10FFFF)])
    for name, rs in binary.items():
        add('bin:' + name, rs)
        for alias, longname in aliases.items():
            if longname == name:
                add('bin:' + alias, rs)
    add('bin:Assigned', complement(gc['Cn']))
    for alias, rs in gc.items():
        add('gc:' + alias, rs)
    for alias, rs in sc.items():
        add('sc:' + alias, rs)
    for alias, rs in scx.items():
        add('scx:' + alias, rs)

    range_strings = {k: format_ranges_decimal(v) for k, v in tables.items()}
    unique_ranges = []
    range_id = {}
    for key in sorted(tables):
        rs = range_strings[key]
        if rs not in range_id:
            range_id[rs] = len(unique_ranges)
            unique_ranges.append(rs)
    prop_ranges_blob = ';'.join(f'{i}={rs}' for i, rs in enumerate(unique_ranges))
    prop_keys_blob = ';'.join(f'{k}={range_id[range_strings[k]]}' for k in sorted(tables))
    ids_blob = ('start=' + format_ranges_hex(binary['ID_Start']) +
                ';continue=' + format_ranges_hex(binary['ID_Continue']))
    rxstr_blob = ';'.join(f'{k}={emoji[k]}' for k in sorted(emoji))

    # Casing tables (decimal code points; empty special sequences use "-").
    simple_blob = ';'.join(
        f'{cp}:{up}:{lo}' for cp, (up, lo) in sorted(simple.items()))
    def seq_field(seq):
        return '.'.join(str(x) for x in seq) if seq else '-'
    special_blob = ';'.join(
        f'{cp}:{seq_field(lower)}:{seq_field(upper)}:{1 if final else 0}'
        for cp, (lower, upper, final) in sorted(special.items()))
    # Casing context ranges, formatted as decimal ranges.
    cased_blob = format_ranges_decimal(binary['Cased'])
    ci_blob = format_ranges_decimal(binary['Case_Ignorable'])

    # Normalization tables.
    ccc_blob = ';'.join(f'{cp}:{c}' for cp, c in sorted(ccc.items()))
    direct = []
    for cp, (compat, toks) in sorted(decomp.items()):
        direct.append(f'{cp}:{"k" if compat else "c"}:' + '.'.join(str(x) for x in toks))
    decomp_blob = ';'.join(direct)
    comp_blob = ';'.join(f'{a}:{b}:{cp}' for (a, b), cp in sorted(comp.items()))

    # Case closure equivalence classes (offline).
    close0 = build_closure(0, special, simple, fold)
    close1 = build_closure(1, special, simple, fold)
    close0_blob = ';'.join(','.join(str(x) for x in cl) for cl in close0)
    close1_blob = ';'.join(','.join(str(x) for x in cl) for cl in close1)

    header = []
    header.append('# Generated from pinned Unicode %s UCD inputs by tools/gen_ucd_awk.py.' % UNICODE_VERSION)
    header.append('# Do not edit by hand.  Regenerate with:')
    header.append('#   /usr/bin/python3 tools/gen_ucd_awk.py')
    header.append('#')
    header.append('# Inputs (all under .deps/ucd17, verified by SHA-256):')
    for rel in sorted(FILES):
        header.append('#   %s  %s' % (FILES[rel][1], rel))
    header.append('#')
    header.append('# All tables are lazy data blobs; no code runs at startup.')
    out = ['\n'.join(header) + '\n']
    blobs = [
        ('ucd_d_prop_ranges', prop_ranges_blob),
        ('ucd_d_prop_keys', prop_keys_blob),
        ('ucd_d_ids', ids_blob),
        ('ucd_d_rxstr', rxstr_blob),
        ('ucd_d_simple_case', simple_blob),
        ('ucd_d_special_case', special_blob),
        ('ucd_d_cased', cased_blob),
        ('ucd_d_caseignorable', ci_blob),
        ('ucd_d_ccc', ccc_blob),
        ('ucd_d_decomp', decomp_blob),
        ('ucd_d_comp', comp_blob),
        ('ucd_d_close0', close0_blob),
        ('ucd_d_close1', close1_blob),
    ]
    for name, data in blobs:
        out.append(emit_blob_func(name, data))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text('\n'.join(out), encoding='ascii')
    print(f'wrote {OUT} ({OUT.stat().st_size} bytes): '
          f'{len(tables)} property keys/{len(unique_ranges)} range sets, '
          f'{len(emoji)} string properties, {len(simple)} simple case, '
          f'{len(special)} special case, {len(ccc)} ccc, {len(decomp)} decompositions, '
          f'{len(comp)} composition pairs, {len(close0)}/{len(close1)} closure classes '
          f'({sum(len(c) for c in close0)}/{sum(len(c) for c in close1)} code points)',
          file=sys.stderr)


if __name__ == '__main__':
    main()
