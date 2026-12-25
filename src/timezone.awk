# Pure-AWK IANA time zone support (public prefix tz_).
#
# Data tables live in src/data_tz.awk (generated from tzdata TZif files) and
# are decoded lazily, one zone at a time, on first use.  Offsets are computed
# from stored transitions, and beyond the last transition from the TZif v2/v3
# POSIX TZ footer, including the M/J/n rule forms and negative or >24h times.
#
# Public API:
#   tz_default()                    -> default zone id ("UTC" unless ENVIRON["TZ"]
#                                      names a known zone)
#   tz_canon(id)                    -> canonical IANA id, "" if unknown
#                                      (case-insensitive, links included)
#   tz_offset_ms(zone, epoch_ms)    -> UTC offset in ms as decimal string, or ""
#   tz_local_offsets(zone, local_ms)-> "former latter" offsets in ms, or ""
#
# All arithmetic uses AWK doubles; values are exact integers throughout the
# Temporal range (|epoch_ms| <= 8.64e15 < 2^53).

# ---------------------------------------------------------------------------
# Small numerical/civil-date helpers

function tzd_floor(x,   y) {
    y = int(x)
    if (y > x) y--
    return y
}

# floor(ms / 86400000) with an exact integer correction after rounding.
function tzd_dayfloor(ms,   d, r) {
    d = tzd_floor(ms / 86400000)
    r = ms - d * 86400000
    if (r < 0) d--
    else if (r >= 86400000) d++
    return d
}

function tzd_isleap(y) {
    return ((y % 4 == 0 && y % 100 != 0) || y % 400 == 0) ? 1 : 0
}

function tzd_dim(y, m) {
    if (m == 2) return tzd_isleap(y) ? 29 : 28
    if (m == 4 || m == 6 || m == 9 || m == 11) return 30
    return 31
}

# Days since 1970-01-01 for proleptic Gregorian y-m-d (m 1..12).
function tzd_days(y, m, d,   yy, era, yoe, doy, doe, mp) {
    yy = y
    if (m <= 2) yy--
    era = tzd_floor(yy / 400)
    yoe = yy - era * 400
    mp = (m > 2) ? m - 3 : m + 9
    doy = int((153 * mp + 2) / 5) + d - 1
    doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
    return era * 146097 + doe - 719468
}

# Sets TZD_CY, TZD_CM (1..12), TZD_CD from days since epoch.
function tzd_civil(z,   era, doe, yoe, doy, mp) {
    z += 719468
    era = tzd_floor(z / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    TZD_CY = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    TZD_CD = doy - int((153 * mp + 2) / 5) + 1
    TZD_CM = (mp < 10) ? mp + 3 : mp - 9
}

function tzd_year_ms(ms,   d) {
    d = tzd_dayfloor(ms)
    tzd_civil(d)
    return TZD_CY
}

# 0 = Sunday .. 6 = Saturday
function tzd_wday(days,   r) {
    r = (days + 4) % 7
    if (r < 0) r += 7
    return r
}

# ---------------------------------------------------------------------------
# Lazy name table and zone loader

function tzd_load_names(   tbl, lines, nl, i, f, nf, lc, id, canon) {
    if (TZD_NamesLoaded) return
    tbl = tzdata_nametable()
    nl = split(tbl, lines, "\n")
    id = 0
    for (i = 1; i <= nl; i++) {
        if (lines[i] == "") continue
        nf = split(lines[i], f, "|")
        if (f[1] == "C") {
            if (nf < 2) continue
            canon = f[2]
            id++
            lc = tolower(canon)
            TZD_CANON[lc] = canon
            TZD_ID[lc] = id
            TZD_CANONID[canon] = id
            TZD_ZONES[id] = canon
        } else if (f[1] == "A") {
            if (nf < 3) continue
            lc = tolower(f[2])
            canon = f[3]
            TZD_CANON[lc] = canon
            TZD_ID[lc] = TZD_CANONID[canon]
        }
    }
    TZD_ZoneCount = id
    TZD_NamesLoaded = 1
}

function tzd_b36(s,   i, n, v, neg, ch, d) {
    neg = 0
    i = 1
    n = length(s)
    if (substr(s, 1, 1) == "-") { neg = 1; i = 2 }
    v = 0
    for (; i <= n; i++) {
        ch = substr(s, i, 1)
        d = index("0123456789abcdefghijklmnopqrstuvwxyz", ch) - 1
        v = v * 36 + d
    }
    return neg ? -v : v
}

function tzd_parse_trans(id, s,   i, L, ch, neg, val, base, cnt, oi) {
    i = 1
    L = length(s)
    neg = 0
    val = 0
    base = 0
    cnt = 0
    while (i <= L) {
        ch = substr(s, i, 1)
        if (ch == "-") {
            neg = 1
            i++
            continue
        }
        oi = index("ABCDEFGHIJKLMNOPQRSTUVWXYZ", ch)
        if (oi > 0) {
            if (neg) val = -val
            if (cnt == 0) base = val
            else base += val
            cnt++
            TZD_T[id, cnt] = base * 1000
            TZD_O[id, cnt] = TZD_OFF[id, oi]
            val = 0
            neg = 0
            i++
        } else {
            val = val * 36 + (index("0123456789abcdefghijklmnopqrstuvwxyz", ch) - 1)
            i++
        }
    }
    TZD_NT[id] = cnt
    if (cnt > 0) TZD_LASTT[id] = TZD_T[id, cnt]
}

function tzd_load_zone(id,   blob, parts, nf, offs, n, i) {
    blob = tzdata_blob(id)
    nf = split(blob, parts, "|")
    n = split(parts[1], offs, ",")
    for (i = 1; i <= n; i++) TZD_OFF[id, i] = tzd_b36(offs[i]) * 1000
    TZD_INIT[id] = TZD_OFF[id, 1]
    TZD_NT[id] = 0
    TZD_LASTT[id] = 0
    TZD_HASFOOTER[id] = 0
    TZD_FDST[id] = 0
    TZD_FSTD[id] = 0
    TZD_FDSTOFF[id] = 0
    if (nf >= 2 && parts[2] != "") tzd_parse_footer(id, parts[2])
    if (nf >= 3 && parts[3] != "") tzd_parse_trans(id, parts[3])
    TZD_Loaded[id] = 1
}

function tzd_resolve(zone,   lc, id) {
    if (zone == "") return 0
    if (!TZD_NamesLoaded) tzd_load_names()
    lc = tolower(zone)
    if (!(lc in TZD_ID)) return 0
    id = TZD_ID[lc]
    if (!TZD_Loaded[id]) tzd_load_zone(id)
    return id
}

# ---------------------------------------------------------------------------
# TZif POSIX footer parser (TZD_PP is the shared cursor)

function tzd_pdigits(s,   p, L, ch, v, i) {
    p = TZD_PP
    L = TZD_PL
    v = 0
    while (p <= L) {
        ch = substr(s, p, 1)
        i = index("0123456789", ch)
        if (i > 0) {
            v = v * 10 + (i - 1)
            p++
        } else break
    }
    TZD_PP = p
    return v
}

function tzd_pname(s,   p, L, c, start) {
    p = TZD_PP
    L = TZD_PL
    start = p
    if (p <= L && substr(s, p, 1) == "<") {
        p++
        while (p <= L && substr(s, p, 1) != ">") p++
        if (p > L) { TZD_POK = 0; return "" }
        p++
        TZD_PP = p
        return substr(s, start, p - start)
    }
    while (p <= L) {
        c = substr(s, p, 1)
        if (index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz", c) > 0) p++
        else break
    }
    TZD_PP = p
    if (p == start) { TZD_POK = 0; return "" }
    return substr(s, start, p - start)
}

function tzd_poff(s,   p, L, c, sign, st, h, m, sec) {
    p = TZD_PP
    L = TZD_PL
    sign = 1
    if (p <= L) {
        c = substr(s, p, 1)
        if (c == "+") p++
        else if (c == "-") { sign = -1; p++ }
    }
    st = p
    TZD_PP = p
    h = tzd_pdigits(s)
    p = TZD_PP
    if (p == st) { TZD_POK = 0; return 0 }
    m = 0
    sec = 0
    if (p <= L && substr(s, p, 1) == ":") {
        p++
        st = p
        TZD_PP = p
        m = tzd_pdigits(s)
        p = TZD_PP
        if (p == st) { TZD_POK = 0; return 0 }
        if (p <= L && substr(s, p, 1) == ":") {
            p++
            st = p
            TZD_PP = p
            sec = tzd_pdigits(s)
            p = TZD_PP
            if (p == st) { TZD_POK = 0; return 0 }
        }
    }
    TZD_PP = p
    return sign * (h * 3600 + m * 60 + sec)
}

function tzd_prule(s,   p, L, c, st, m, w, d, n, v) {
    TZD_RKIND = 0
    TZD_RM = 0
    TZD_RW = 0
    TZD_RD = 0
    TZD_RN = 0
    TZD_RSEC = 7200
    p = TZD_PP
    L = TZD_PL
    if (p > L) { TZD_POK = 0; return }
    c = substr(s, p, 1)
    if (c == "M") {
        TZD_RKIND = 0
        p++
        TZD_PP = p; st = p
        m = tzd_pdigits(s); p = TZD_PP
        if (p == st || substr(s, p, 1) != ".") { TZD_POK = 0; return }
        p++
        TZD_PP = p; st = p
        w = tzd_pdigits(s); p = TZD_PP
        if (p == st || substr(s, p, 1) != ".") { TZD_POK = 0; return }
        p++
        TZD_PP = p; st = p
        d = tzd_pdigits(s); p = TZD_PP
        if (p == st) { TZD_POK = 0; return }
        TZD_RM = m
        TZD_RW = w
        TZD_RD = d
    } else if (c == "J") {
        TZD_RKIND = 1
        p++
        TZD_PP = p; st = p
        n = tzd_pdigits(s); p = TZD_PP
        if (p == st) { TZD_POK = 0; return }
        TZD_RN = n
    } else {
        TZD_RKIND = 2
        TZD_PP = p; st = p
        n = tzd_pdigits(s); p = TZD_PP
        if (p == st) { TZD_POK = 0; return }
        TZD_RN = n
    }
    if (p <= L && substr(s, p, 1) == "/") {
        p++
        TZD_PP = p
        v = tzd_poff(s)
        if (!TZD_POK) return
        TZD_RSEC = v
        p = TZD_PP
    }
    TZD_PP = p
}

function tzd_parse_footer(id, s,   name, stdp, dstp, p) {
    TZD_PL = length(s)
    TZD_PP = 1
    TZD_POK = 1
    TZD_HASFOOTER[id] = 1
    TZD_FDST[id] = 0
    TZD_FSTD[id] = 0
    TZD_FDSTOFF[id] = 0
    name = tzd_pname(s)
    if (!TZD_POK || name == "") return
    stdp = tzd_poff(s)
    if (!TZD_POK) return
    TZD_FSTD[id] = 0 - stdp * 1000
    p = TZD_PP
    if (p > TZD_PL) return
    name = tzd_pname(s)
    if (!TZD_POK || name == "") return
    p = TZD_PP
    if (p <= TZD_PL && substr(s, p, 1) == ",") {
        TZD_FDSTOFF[id] = TZD_FSTD[id] + 3600000
    } else {
        dstp = tzd_poff(s)
        if (!TZD_POK) return
        TZD_FDSTOFF[id] = 0 - dstp * 1000
        p = TZD_PP
    }
    if (p > TZD_PL || substr(s, p, 1) != ",") return
    p++
    TZD_PP = p
    tzd_prule(s)
    if (!TZD_POK) return
    TZD_FSK[id] = TZD_RKIND
    TZD_FSM[id] = TZD_RM
    TZD_FSW[id] = TZD_RW
    TZD_FSD[id] = TZD_RD
    TZD_FSN[id] = TZD_RN
    TZD_FSSEC[id] = TZD_RSEC
    p = TZD_PP
    if (p > TZD_PL || substr(s, p, 1) != ",") return
    p++
    TZD_PP = p
    tzd_prule(s)
    if (!TZD_POK) return
    TZD_FEK[id] = TZD_RKIND
    TZD_FEM[id] = TZD_RM
    TZD_FEW[id] = TZD_RW
    TZD_FED[id] = TZD_RD
    TZD_FEN[id] = TZD_RN
    TZD_FESEC[id] = TZD_RSEC
    TZD_FDST[id] = 1
}

# ---------------------------------------------------------------------------
# Transition/rule offset calculation

function tzd_ruleday(y, kind, m, w, d, n,   days, dow, first, day, dim) {
    if (kind == 0) {                      # Mm.w.d
        days = tzd_days(y, m, 1)
        dow = tzd_wday(days)
        first = 1 + ((d - dow + 7) % 7)
        day = first + (w - 1) * 7
        dim = tzd_dim(y, m)
        if (day > dim) day -= 7
        return tzd_days(y, m, day)
    }
    if (kind == 1) {                      # Jn: 1..365, Feb 29 not counted
        days = tzd_days(y, 1, 1) + (n - 1)
        if (n >= 60 && tzd_isleap(y)) days++
        return days
    }
    return tzd_days(y, 1, 1) + n         # n: 0..365
}

function tzd_rule_ms(id, which, y,   day, sec, off) {
    if (which == 1) {
        day = tzd_ruleday(y, TZD_FSK[id], TZD_FSM[id], TZD_FSW[id], TZD_FSD[id], TZD_FSN[id])
        sec = TZD_FSSEC[id]
        off = TZD_FSTD[id]
    } else {
        day = tzd_ruleday(y, TZD_FEK[id], TZD_FEM[id], TZD_FEW[id], TZD_FED[id], TZD_FEN[id])
        sec = TZD_FESEC[id]
        off = TZD_FDSTOFF[id]
    }
    return day * 86400000 + sec * 1000 - off
}

function tzd_footer_off(id, ms,   year, y, st, en, best, state) {
    if (!TZD_FDST[id]) return TZD_FSTD[id]
    year = tzd_year_ms(ms)
    best = -1e300
    state = 0
    for (y = year - 1; y <= year + 1; y++) {
        st = tzd_rule_ms(id, 1, y)
        en = tzd_rule_ms(id, 2, y)
        if (st <= ms && st > best) { best = st; state = 1 }
        if (en <= ms && en >= best) { best = en; state = 0 }
    }
    if (best > -1e299) return state ? TZD_FDSTOFF[id] : TZD_FSTD[id]
    st = tzd_rule_ms(id, 1, year)
    en = tzd_rule_ms(id, 2, year)
    if (st <= en) state = (ms >= st && ms < en)
    else state = (ms >= st || ms < en)
    return state ? TZD_FDSTOFF[id] : TZD_FSTD[id]
}

function tzd_off_ms(id, ms,   n, lo, hi, mid) {
    n = TZD_NT[id]
    if (n > 0) {
        if (ms < TZD_T[id, 1]) return TZD_INIT[id]
        if (ms <= TZD_T[id, n]) {
            lo = 1
            hi = n
            while (lo < hi) {
                mid = int((lo + hi + 1) / 2)
                if (TZD_T[id, mid] <= ms) lo = mid
                else hi = mid - 1
            }
            return TZD_O[id, lo]
        }
        if (TZD_HASFOOTER[id]) return tzd_footer_off(id, ms)
        return TZD_O[id, n]
    }
    if (TZD_HASFOOTER[id]) return tzd_footer_off(id, ms)
    return TZD_INIT[id]
}

# ---------------------------------------------------------------------------
# Local time -> former/latter offsets

function tzd_lowerbound(id, target,   lo, hi, mid, n) {
    n = TZD_NT[id]
    lo = 1
    hi = n + 1
    while (lo < hi) {
        mid = int((lo + hi) / 2)
        if (TZD_T[id, mid] < target) lo = mid + 1
        else hi = mid
    }
    return lo
}

function tzd_event(t, ob, oa) {
    TZD_EC++
    TZD_ET[TZD_EC] = t
    TZD_EOB[TZD_EC] = ob
    TZD_EOA[TZD_EC] = oa
}

# Collect offset-change events near UTC instant center (ms), setting
# TZD_EC and TZD_ET/EOB/EOA.  TZif transitions are authoritative up to the
# last stored transition; afterwards the POSIX footer's annual events apply.
function tzd_collect_events(id, center,   lo, hi, n, idx, t, ob, oa, lastT, year, y, st, en) {
    TZD_EC = 0
    lo = center - 259200000
    hi = center + 259200000
    n = TZD_NT[id]
    if (n > 0) {
        idx = tzd_lowerbound(id, lo)
        while (idx <= n && TZD_T[id, idx] <= hi) {
            t = TZD_T[id, idx]
            ob = (idx == 1) ? TZD_INIT[id] : TZD_O[id, idx - 1]
            oa = TZD_O[id, idx]
            tzd_event(t, ob, oa)
            idx++
        }
        lastT = TZD_T[id, n]
    }
    if (TZD_FDST[id]) {
        year = tzd_year_ms(center)
        for (y = year - 2; y <= year + 2; y++) {
            st = tzd_rule_ms(id, 1, y)
            en = tzd_rule_ms(id, 2, y)
            if ((n == 0 || st > lastT) && st >= lo && st <= hi)
                tzd_event(st, TZD_FSTD[id], TZD_FDSTOFF[id])
            if ((n == 0 || en > lastT) && en >= lo && en <= hi)
                tzd_event(en, TZD_FDSTOFF[id], TZD_FSTD[id])
        }
    }
}

function tzd_addcand(o,   i) {
    for (i = 1; i <= TZD_CN; i++)
        if (TZD_CAND[i] == o) return
    TZD_CN++
    TZD_CAND[TZD_CN] = o
}

# ---------------------------------------------------------------------------
# Public API

function tz_canon(zone,   lc) {
    if (zone == "") return ""
    if (!TZD_NamesLoaded) tzd_load_names()
    lc = tolower(zone)
    if (lc in TZD_CANON) return TZD_CANON[lc]
    return ""
}

function tz_default(   s, c) {
    if (!TZD_DefaultDone) {
        TZD_DefaultDone = 1
        TZD_Default = "UTC"
        s = ENVIRON["TZ"]
        if (s != "") {
            if (substr(s, 1, 1) == ":") s = substr(s, 2)
            c = tz_canon(s)
            if (c != "") TZD_Default = c
        }
    }
    return TZD_Default
}

function tzd_fmt(ms) {
    if (ms == 0) return "0"
    return sprintf("%.0f", ms)
}

function tz_offset_ms(zone, epoch_ms,   id, ms, off) {
    if (zone == "") zone = tz_default()
    id = tzd_resolve(zone)
    if (!id) return ""
    ms = epoch_ms + 0
    off = tzd_off_ms(id, ms)
    return tzd_fmt(off)
}

function tz_local_offsets(zone, local_ms,   id, L, i, nv, o, u, oMin, oMax, minU, maxU, o1, o2) {
    if (zone == "") zone = tz_default()
    id = tzd_resolve(zone)
    if (!id) return ""
    L = local_ms + 0
    TZD_CN = 0
    tzd_addcand(tzd_off_ms(id, L - 259200000))
    tzd_addcand(tzd_off_ms(id, L))
    tzd_addcand(tzd_off_ms(id, L + 259200000))
    tzd_collect_events(id, L)
    for (i = 1; i <= TZD_EC; i++) {
        tzd_addcand(TZD_EOB[i])
        tzd_addcand(TZD_EOA[i])
    }
    nv = 0
    oMin = 0; oMax = 0; minU = 0; maxU = 0
    for (i = 1; i <= TZD_CN; i++) {
        o = TZD_CAND[i]
        u = L - o
        if (tzd_off_ms(id, u) == o) {
            nv++
            if (nv == 1 || u < minU) { minU = u; oMin = o }
            if (nv == 1 || u > maxU) { maxU = u; oMax = o }
        }
    }
    if (nv >= 2) return tzd_fmt(oMin) " " tzd_fmt(oMax)
    if (nv == 1) return tzd_fmt(oMin) " " tzd_fmt(oMin)
    # Non-existent local time (spring-forward gap): ICU FORMER is the offset
    # before the transition and LATTER the offset after it.
    for (i = 1; i <= TZD_EC; i++) {
        if (TZD_EOB[i] < TZD_EOA[i] &&
            TZD_ET[i] + TZD_EOB[i] <= L && L < TZD_ET[i] + TZD_EOA[i])
            return tzd_fmt(TZD_EOB[i]) " " tzd_fmt(TZD_EOA[i])
    }
    o1 = tzd_off_ms(id, L - 259200000)
    o2 = tzd_off_ms(id, L + 259200000)
    return tzd_fmt(o1) " " tzd_fmt(o2)
}
