#!/usr/bin/python3
"""Fetch Unicode 17 UCD inputs and generate build/ucd17.inc for jsawk-host."""
from pathlib import Path
import hashlib
import sys
import urllib.request

ROOT = Path(__file__).resolve().parent.parent
UCD = ROOT / '.deps/ucd17'
OUT = ROOT / 'build/ucd17.inc'

FILES = {
    'extracted/DerivedGeneralCategory.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/extracted/DerivedGeneralCategory.txt',
         'd62e5bab70ca74f099343f71224fa051cb1fdd61a1ab45c0488c44cfc0b6102e'),
    'extracted/DerivedBinaryProperties.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/extracted/DerivedBinaryProperties.txt',
         '13dd09d35a9377e33eb388a01e6581d4bfec6b2685316078c341982fa444071a'),
    'DerivedCoreProperties.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/DerivedCoreProperties.txt',
         '24c7fed1195c482faaefd5c1e7eb821c5ee1fb6de07ecdbaa64b56a99da22c08'),
    'PropList.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/PropList.txt',
         '130dcddcaadaf071008bdfce1e7743e04fdfbc910886f017d9f9ac931d8c64dd'),
    'DerivedNormalizationProps.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/DerivedNormalizationProps.txt',
         '71fd6a206a2c0cdd41feb6b7f656aa31091db45e9cedc926985d718397f9e488'),
    'Scripts.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/Scripts.txt',
         '9f5e50d3abaee7d6ce09480f325c706f485ae3240912527e651954d2d6b035bf'),
    'ScriptExtensions.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/ScriptExtensions.txt',
         'ec2107e58825a1586acee8e0911ce18260394ac8b87e535ca325f1ccbeb06bc6'),
    'PropertyAliases.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/PropertyAliases.txt',
         '4441f573caf952ffece1d7c892e7715bd7136dfc26f96eb6f268bf1e474715fb'),
    'PropertyValueAliases.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/PropertyValueAliases.txt',
         '64e9a5f76f7a1e8b5a47d6a1f9a26522a251208f5276bdfa1559dac7cf2e827a'),
    'emoji/emoji-data.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/emoji/emoji-data.txt',
         '2cb2bb9455cda83e8481541ecf5b6dfda66a3bb89efa3fa7c5297eccf607b72b'),
    'emoji/emoji-sequences.txt':
        ('https://www.unicode.org/Public/17.0.0/emoji/emoji-sequences.txt',
         '12cc8267dc33cbd11ed32bcf6fc5dc2ad9c7a77bae1bdfba2f41b1b9b3ead8dd'),
     'emoji/emoji-zwj-sequences.txt':
        ('https://www.unicode.org/Public/17.0.0/emoji/emoji-zwj-sequences.txt',
         '5b25441daed2322b068c5e70cda522946a4f0274df864445a1965a92e5fc5cad'),
    'UnicodeData.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/UnicodeData.txt',
         '2e1efc1dcb59c575eedf5ccae60f95229f706ee6d031835247d843c11d96470c'),
    'SpecialCasing.txt':
        ('https://www.unicode.org/Public/17.0.0/ucd/SpecialCasing.txt',
         'efc25faf19de21b92c1194c111c932e03d2a5eaf18194e33f1156e96de4c9588'),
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
    path, (url, sha) = UCD / rel, FILES[rel]
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != sha:
        path.parent.mkdir(parents=True, exist_ok=True)
        print(f'fetching {url}', file=sys.stderr)
        with urllib.request.urlopen(url, timeout=60) as r:
            data = r.read()
        if hashlib.sha256(data).hexdigest() != sha:
            raise SystemExit(f'SHA-256 mismatch for {url}')
        path.write_bytes(data)
    return path.read_text(encoding='utf-8')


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
        for alias in f[1:]:
            if alias:
                if short not in cats:
                    raise SystemExit(f'unknown general category {short}')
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
    # Build Script_Extensions: listed ranges replace the Script default.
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
    # Every script value alias must resolve to its long name even if empty.
    out_sc = {}
    out_scx = {}
    for alias, longname in aliases.items():
        out_sc[alias] = by_long.get(longname, [])
        out_scx[alias] = scx.get(longname, by_long.get(longname, []))
    return out_sc, out_scx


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
    for f in records(load('UnicodeData.txt')):
        cp = int(f[0], 16)
        up = int(f[12], 16) if len(f) > 12 and f[12] else 0
        lo = int(f[13], 16) if len(f) > 13 and f[13] else 0
        if up or lo:
            simple[cp] = (up, lo)
    return special, simple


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


def cpp_str(s):
    # ASCII-only data/keys; split long literals for compiler friendliness.
    if not s:
        return '""'
    parts = []
    for i in range(0, len(s), 1200):
        chunk = s[i:i + 1200]
        parts.append('"' + chunk.replace('\\', '\\\\').replace('"', '\\"') + '"')
    return '\n    '.join(parts)


def main():
    binary = parse_binary_sources()
    gc = parse_gc()
    sc, scx = parse_scripts()
    emoji = parse_emoji_strings()
    special_case, simple_case = parse_casing()

    # Property aliases for binary properties.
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
    add('ids:start', binary['ID_Start'])
    add('ids:continue', binary['ID_Continue'])
    for name, data in emoji.items():
        tables['str:' + name] = data

    # Flatten range tables, sharing data for identical range lists.
    range_data = []
    entries = []
    offsets = {}
    for key in sorted(k for k in tables if not k.startswith('str:')):
        rs = tables[key]
        sig = tuple(rs)
        if sig in offsets:
            off = offsets[sig]
        else:
            off = len(range_data) // 2
            offsets[sig] = off
            for lo, hi in rs:
                range_data.extend((lo, hi))
        entries.append((key, off, len(rs)))
    string_entries = [(k, tables[k]) for k in sorted(tables) if k.startswith('str:')]

    OUT.parent.mkdir(parents=True, exist_ok=True)
    with OUT.open('w', encoding='ascii') as o:
        o.write('// Generated from pinned Unicode 17.0.0 UCD files by host/gen_ucd.py.\n')
        o.write('// Do not edit by hand.\n')
        o.write('static const uint32_t ucd_range_data[] = {\n')
        for i in range(0, len(range_data), 16):
            o.write('  ' + ','.join(str(x) for x in range_data[i:i + 16]) + ',\n')
        o.write('};\n')
        o.write('struct UcdRangeEntry { const char *key; uint32_t off; uint32_t n; };\n')
        o.write('static const UcdRangeEntry ucd_range_entries[] = {\n')
        for key, off, n in entries:
            o.write(f'  {{"{key}", {off}u, {n}u}},\n')
        o.write('};\n')
        o.write('struct UcdStringEntry { const char *key; const char *data; };\n')
        o.write('static const UcdStringEntry ucd_string_entries[] = {\n')
        for key, data in string_entries:
            o.write(f'  {{"{key}",\n    {cpp_str(data)}}},\n')
        o.write('};\n')
        o.write('struct UcdSpecialCase { uint32_t cp; uint32_t lower[4]; uint8_t nlower; uint32_t upper[4]; uint8_t nupper; uint8_t final_sigma; };\n')
        o.write('static const UcdSpecialCase ucd_special_case[] = {\n')
        for cp in sorted(special_case):
            lower, upper, final_sigma = special_case[cp]
            if len(lower) > 4 or len(upper) > 4:
                raise SystemExit(f'special casing too long for {cp:x}')
            lv = ', '.join(f'0x{x:04x}' for x in lower) or '0'
            uv = ', '.join(f'0x{x:04x}' for x in upper) or '0'
            o.write(f'  {{0x{cp:04x}, {{{lv}}}, {len(lower)}, {{{uv}}}, {len(upper)}, {1 if final_sigma else 0}}},\n')
        o.write('};\n')
        o.write('struct UcdSimpleCase { uint32_t cp; uint32_t upper; uint32_t lower; };\n')
        o.write('static const UcdSimpleCase ucd_simple_case[] = {\n')
        for cp in sorted(simple_case):
            up, lo = simple_case[cp]
            o.write(f'  {{0x{cp:04x}, 0x{up:04x}, 0x{lo:04x}}},\n')
        o.write('};\n')
    print(f'UCD 17: {len(entries)} range tables, {len(string_entries)} string tables, '
          f'{len(range_data)//2} ranges, {len(special_case)} special case, '
          f'{len(simple_case)} simple case', file=sys.stderr)


if __name__ == '__main__':
    main()
