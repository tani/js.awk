#!/usr/bin/env python3
"""Generate src/data_tz.awk from the system IANA tzdata/zoneinfo database.

The generated file is committed; the AWK runtime never reads /usr/share/zoneinfo
and the Makefile never runs this tool.  Re-run manually to refresh the tables:

    /usr/bin/python3 tools/gen_tz_awk.py

Data layout (all zone data is ASCII, lazily decoded per zone by timezone.awk):

  * zone blob: <offsets>|<posix_footer>|<transitions>
      offsets      comma-separated signed base36 UTC offsets in seconds.  The
                   first entry is the offset in effect before the first
                   transition (TZif local time type 0 / first standard type).
      posix_footer TZif v2/v3 POSIX TZ footer (may be empty).
      transitions  first transition time (signed base36 seconds since epoch)
                   followed by each subsequent delta (unsigned base36), each
                   immediately followed by an uppercase letter A..Z indexing
                   the offsets list.  Example: "-3k...B2f...A".
  * name table: lines "C|<canonical>" for zones and "A|<alias>|<canonical>"
                   for links, compressed as a chunked AWK string literal.
  * zone blobs are returned by tzdata_blob(id), one branch per zone, also as
    chunked AWK string literals so mawk never parses a huge string token.

Canonicalization follows IANA tzdata links, except that the zero-offset
universal names Etc/UTC and Etc/GMT (and links to them, including UTC and GMT)
canonicalize to "UTC", matching ECMA-402/Temporal conventions.
"""

import argparse
import hashlib
import os
import struct
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

NON_ZONE_FILES = {
    "iso3166.tab", "leap-seconds.list", "leapseconds", "tzdata.zi",
    "zone.tab", "zone1970.tab", "zonenow.tab", "localtime", "posixrules",
}

B36 = "0123456789abcdefghijklmnopqrstuvwxyz"


def b36(n):
    if n < 0:
        return "-" + b36(-n)
    if n == 0:
        return "0"
    out = []
    while n:
        n, r = divmod(n, 36)
        out.append(B36[r])
    return "".join(reversed(out))


def awk_escape(s):
    out = []
    for ch in s:
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "\n":
            out.append("\\n")
        elif ch == "\t":
            out.append("\\t")
        elif ch == "\r":
            out.append("\\r")
        elif 32 <= ord(ch) < 127:
            out.append(ch)
        else:
            raise ValueError("non-ASCII character in TZ data: %r" % (ch,))
    return "".join(out)


def awk_string_assign(var, text, indent="        ", chunk=480):
    """Return lines assigning text (split into short literals) to var."""
    if text == "":
        return [f'{indent}{var} = ""']
    lines = []
    for i in range(0, len(text), chunk):
        piece = awk_escape(text[i:i + chunk])
        if i == 0:
            lines.append(f'{indent}{var} = "{piece}"')
        else:
            lines.append(f'{indent}{var} = {var} "{piece}"')
    return lines


def parse_tzif(path):
    """Return (times_seconds, offsets_seconds, initial_offset, footer)."""
    with open(path, "rb") as f:
        b = f.read()
    if len(b) < 44 or b[:4] != b"TZif":
        raise ValueError("not a TZif file: %s" % path)
    ver = b[4:5]

    def header(off):
        if b[off:off + 4] != b"TZif":
            raise ValueError("bad TZif header at %d in %s" % (off, path))
        counts = struct.unpack(">6I", b[off + 20:off + 44])
        return b[off + 4:off + 5], counts, off + 44

    _, c1, p1 = header(0)
    isut, isstd, leap, timecnt, typecnt, charcnt = c1
    end1 = p1 + timecnt * 4 + timecnt + typecnt * 6 + charcnt + leap * 8 + isstd + isut

    if ver in (b"2", b"3", b"4"):
        _, c2, p = header(end1)
        isut, isstd, leap, timecnt, typecnt, charcnt = c2
        times = [struct.unpack(">q", b[p + i * 8:p + i * 8 + 8])[0]
                 for i in range(timecnt)]
        p += timecnt * 8
        idx = list(b[p:p + timecnt])
        p += timecnt
        types = [struct.unpack(">ibB", b[p + i * 6:p + i * 6 + 6])
                 for i in range(typecnt)]
        p += typecnt * 6
        p += charcnt + leap * 12 + isstd + isut
        footer = b[p:]
        if footer[:1] != b"\n" or footer[-1:] != b"\n":
            raise ValueError("bad TZif footer in %s: %r" % (path, footer))
        footer = footer[1:-1].decode("ascii")
    else:
        # TZif v1 file (no 64-bit block, no POSIX footer).
        p = p1
        times = [struct.unpack(">i", b[p + i * 4:p + i * 4 + 4])[0]
                 for i in range(timecnt)]
        p += timecnt * 4
        idx = list(b[p:p + timecnt])
        p += timecnt
        types = [struct.unpack(">ibB", b[p + i * 6:p + i * 6 + 6])
                 for i in range(typecnt)]
        footer = ""

    if not typecnt:
        raise ValueError("TZif file with no local time types: %s" % path)
    if any(i >= typecnt for i in idx):
        raise ValueError("bad transition type index in %s" % path)
    # RFC 8536/tzcode: before the first transition, the first standard-time
    # type applies (falls back to type 0 if a file has only DST types).
    init_type = 0
    for i, t in enumerate(types):
        if t[1] == 0:
            init_type = i
            break
    initial_offset = types[init_type][0]
    offsets = [types[i][0] for i in idx]
    for i in range(1, len(times)):
        if times[i] <= times[i - 1]:
            raise ValueError("non-increasing transitions in %s" % path)
    return times, offsets, initial_offset, footer


def zone_entries(zi_path):
    """Return (zone_names, links) from tzdata.zi."""
    zones = []
    links = {}
    with open(zi_path, "r", encoding="ascii") as f:
        for line in f:
            if line.startswith("Z "):
                fld = line.split()
                if len(fld) >= 2:
                    zones.append(fld[1])
            elif line.startswith("L "):
                fld = line.split()
                if len(fld) >= 3:
                    links[fld[2]] = fld[1]
    return zones, links


def collect_db(zoneinfo, zi_path):
    zones, raw_links = zone_entries(zi_path)

    def norm_canon(name):
        if name in ("Etc/UTC", "Etc/GMT"):
            return "UTC"
        return name

    # Resolve links transitively, then normalize universal zero names.
    def resolve(name, seen=None):
        if seen is None:
            seen = set()
        if name in seen:
            raise ValueError("link cycle at %s" % name)
        if name in raw_links:
            seen.add(name)
            return resolve(raw_links[name], seen)
        return name

    canonical_set = set(norm_canon(z) for z in zones)
    aliases = {}
    # A zone whose canonical spelling is normalized (Etc/UTC, Etc/GMT) remains
    # available as an alias of the normalized canonical name.
    for z in zones:
        c = norm_canon(z)
        if c != z:
            aliases[z] = c
    for alias, target in raw_links.items():
        c = norm_canon(resolve(target))
        if alias == c:
            continue
        aliases[alias] = c
    # Include filesystem links not listed in tzdata.zi, and pick file paths.
    fs_zones = {}
    for dp, dns, fns in os.walk(zoneinfo):
        dns[:] = [d for d in dns if d not in ("posix", "right", "posixrules.d")]
        for fn in fns:
            p = os.path.join(dp, fn)
            rel = os.path.relpath(p, zoneinfo)
            if rel in NON_ZONE_FILES or rel.split(os.sep)[0] in ("posix", "right"):
                continue
            if os.path.islink(p):
                tgt = os.path.realpath(p)
                if not (tgt == zoneinfo or tgt.startswith(zoneinfo + os.sep)):
                    continue
                trel = os.path.relpath(tgt, zoneinfo)
                c = norm_canon(trel)
                if c in canonical_set and rel != c:
                    aliases.setdefault(rel, c)
                continue
            if rel not in fs_zones:
                fs_zones[rel] = p
    # Zones present on disk but absent from tzdata.zi.
    for rel in sorted(fs_zones):
        c = norm_canon(rel)
        if c not in canonical_set:
            canonical_set.add(c)

    canonical = sorted(canonical_set)
    # Map canonical zone id -> TZif file path.
    file_for = {}
    for c in canonical:
        candidates = [c]
        if c == "UTC":
            candidates = ["Etc/UTC", "UTC", "Etc/GMT"]
        found = None
        for cand in candidates:
            p = os.path.join(zoneinfo, cand)
            if os.path.isfile(p):
                found = os.path.realpath(p)
                if not (found == zoneinfo or found.startswith(zoneinfo + os.sep)):
                    raise ValueError("zone %s resolves outside zoneinfo" % cand)
                break
        if found is None:
            raise ValueError("missing TZif file for zone %s under %s" % (c, zoneinfo))
        file_for[c] = found

    # tzdata.zi link targets must be known canonical zones.
    for alias, c in aliases.items():
        if c not in canonical_set:
            raise ValueError("alias %s targets unknown zone %s" % (alias, c))
    # Case-insensitive uniqueness of all names.
    names = {}
    for c in canonical:
        lc = c.lower()
        if lc in names:
            raise ValueError("case-insensitive duplicate names: %s / %s" % (names[lc], c))
        names[lc] = c
    for a in sorted(aliases):
        if a in canonical_set:
            # A zone name shadows a link of the same spelling; keep the zone.
            del aliases[a]
            continue
        lc = a.lower()
        if lc in names:
            raise ValueError("case-insensitive duplicate names: %s / %s" % (names[lc], a))
        names[lc] = a
    return canonical, aliases, file_for


def generate(zoneinfo, zi_path, out_path):
    canonical, aliases, file_for = collect_db(zoneinfo, zi_path)
    with open(zi_path, "rb") as f:
        zi_hash = hashlib.sha256(f.read()).hexdigest()
    version = "unknown"
    with open(zi_path, "r", encoding="ascii", errors="replace") as f:
        for line in f:
            if line.startswith("# version "):
                version = line.split()[2]
                break

    blobs = {}
    total_trans = 0
    for c in canonical:
        times, offsets, init_off, footer = parse_tzif(file_for[c])
        total_trans += len(times)
        if "|" in footer or "\n" in footer or "\r" in footer:
            raise ValueError("unexpected character in footer of %s" % c)
        off_list = [init_off]
        off_idx = {init_off: 0}
        parts = []
        prev = 0
        for i, (t, off) in enumerate(zip(times, offsets)):
            if off not in off_idx:
                off_idx[off] = len(off_list)
                off_list.append(off)
                if len(off_list) > 26:
                    raise ValueError("too many distinct offsets in %s" % c)
            if i == 0:
                enc = b36(t)
            else:
                delta = t - prev
                if delta <= 0:
                    raise ValueError("non-increasing transition in %s" % c)
                enc = b36(delta)
            prev = t
            parts.append(enc + chr(ord("A") + off_idx[off]))
        offs_s = ",".join(b36(x) for x in off_list)
        blob = offs_s + "|" + footer + "|" + "".join(parts)
        blobs[c] = blob

    # Name table: canonical entries first, then aliases.
    name_lines = ["C|" + c for c in canonical]
    name_lines += ["A|" + a + "|" + aliases[a] for a in sorted(aliases)]
    name_table = "\n".join(name_lines)

    out = []
    out.append("# Generated by tools/gen_tz_awk.py -- do not edit by hand.")
    out.append("# Source: IANA tzdata %s (system %s, tzdata.zi sha256 %s)"
               % (version, zoneinfo, zi_hash))
    out.append("# Canonical zones: %d; aliases: %d; TZif transitions: %d"
               % (len(canonical), len(aliases), total_trans))
    out.append("# Runtime: pure POSIX AWK (mawk 1.3.4 / gawk 5.2.1 --posix);")
    out.append("# data is decoded lazily per zone by src/timezone.awk.")
    out.append("")
    out.append("function tzdata_nametable(   s) {")
    out.extend(awk_string_assign("s", name_table, indent="    ", chunk=480))
    out.append("    return s")
    out.append("}")
    out.append("")
    out.append("function tzdata_blob(id,   s) {")
    for i, c in enumerate(canonical, 1):
        out.append(f'    if (id == {i}) {{')
        out.extend(awk_string_assign("s", blobs[c], indent="        ", chunk=480))
        out.append("        return s")
        out.append("    }")
    out.append('    return ""')
    out.append("}")
    out.append("")
    os.makedirs(os.path.dirname(out_path) or ".", exist_ok=True)
    tmp = out_path + ".tmp"
    with open(tmp, "w", encoding="ascii", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    os.replace(tmp, out_path)
    return len(canonical), len(aliases), total_trans, os.path.getsize(out_path), version, zi_hash


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--zoneinfo", default="/usr/share/zoneinfo")
    ap.add_argument("--tzdata", default="/usr/share/zoneinfo/tzdata.zi")
    ap.add_argument("--output", default=os.path.join(ROOT, "src", "data_tz.awk"))
    args = ap.parse_args()
    nz, na, nt, size, version, sha = generate(args.zoneinfo, args.tzdata, args.output)
    print("tzdata %s: %d zones, %d aliases, %d transitions; wrote %s (%d bytes)"
          % (version, nz, na, nt, args.output, size))


if __name__ == "__main__":
    main()
