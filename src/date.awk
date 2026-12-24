# Date and Temporal built-ins (prefix date_ / temporal_).
# Time values are AWK numbers (integral ms since epoch) or the string "nan".
# Date objects: Kind[o]=="Date", DateV[o] = time value.

function date_floor(x,   y) {
    y = int(x)
    if (y > x) y--
    return y
}
# floor(a/b) for integral a, positive integral b; remainder left in DateR.
function date_fdiv(a, b,   q, r) {
    q = date_floor(a / b)
    r = a - q * b
    if (r < 0) { q--; r += b }
    else if (r >= b) { q++; r -= b }
    DateR = r
    return q
}
function date_trunc(x) {
    if (x < 0) return 0 - date_floor(0 - x)
    return date_floor(x) + 0
}
function date_isleap(y) {
    return (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
}
function date_dim(y, m) {
    if (m == 2) return date_isleap(y) ? 29 : 28
    if (m == 4 || m == 6 || m == 9 || m == 11) return 30
    return 31
}
# days since 1970-01-01 for proleptic Gregorian y-m-d (m 1..12)
function date_days(y, m, d,   era, yoe, doy, doe) {
    if (m <= 2) y--
    era = date_floor(y / 400)
    yoe = y - era * 400
    doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
    doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
    return era * 146097 + doe - 719468
}
# sets DateCY, DateCM (1..12), DateCD from day number
function date_civil(z,   era, doe, yoe, doy, mp) {
    z += 719468
    era = date_floor(z / 146097)
    doe = z - era * 146097
    yoe = int((doe - int(doe / 1460) + int(doe / 36524) - int(doe / 146096)) / 365)
    DateCY = yoe + era * 400
    doy = doe - (365 * yoe + int(yoe / 4) - int(yoe / 100))
    mp = int((5 * doy + 2) / 153)
    DateCD = doy - int((153 * mp + 2) / 5) + 1
    DateCM = mp < 10 ? mp + 3 : mp - 9
    if (DateCM <= 2) DateCY++
}
# Break time value t (finite integral) into DateY,DateMo(0..11),DateD,DateH,DateMi,DateS,DateMs,DateWd,DateDay
function date_split(t,   days, tod) {
    days = date_fdiv(t, 86400000)
    tod = DateR
    date_civil(days)
    DateY = DateCY; DateMo = DateCM - 1; DateD = DateCD
    DateH = int(tod / 3600000); tod -= DateH * 3600000
    DateMi = int(tod / 60000); tod -= DateMi * 60000
    DateS = int(tod / 1000); DateMs = tod - DateS * 1000
    DateDay = days
    DateWd = date_fdiv(days + 4, 7)
    DateWd = DateR
}
function date_makeday(y, m, dt,   ym, mn, q) {
    if (!(y == y + 0) || !(m == m + 0) || !(dt == dt + 0)) return "nan"
    y = date_trunc(y); m = date_trunc(m); dt = date_trunc(dt)
    q = date_fdiv(m, 12)
    mn = DateR
    ym = y + q
    if (ym > 400000 || ym < -400000) return "nan"
    return date_days(ym, mn + 1, 1) + dt - 1
}
function date_maketime(h, m, s, ms) {
    h = date_trunc(h); m = date_trunc(m); s = date_trunc(s); ms = date_trunc(ms)
    return h * 3600000 + m * 60000 + s * 1000 + ms
}
function date_makedate(day, tm) {
    if ((day "") == "nan" || (tm "") == "nan") return "nan"
    return day * 86400000 + tm
}
function date_clip(t) {
    if ((t "") == "nan") return "nan"
    if (!(t <= 8.64e15 && t >= -8.64e15)) return "nan"
    return date_trunc(t)
}
function date_ret(t) {
    if ((t "") == "nan") return NAN
    return num(t + 0)
}
# timezone support: default zone only
function date_fixedzone() {
    if (DateTZ == "") {
        DateTZ = host_request("TZDEFAULT")
        if (host_error != "" || DateTZ == "") DateTZ = "UTC"
        DateTZFixed = (DateTZ == "UTC" || DateTZ == "Etc/UTC" || DateTZ == "GMT" || DateTZ == "Etc/GMT" || DateTZ == "Etc/UCT" || DateTZ == "Etc/Universal" || DateTZ == "Etc/Zulu" || DateTZ == "Etc/Greenwich" || DateTZ == "Zulu" || DateTZ == "Universal")
    }
    return DateTZFixed
}
function date_off(t,   r,k) {
    if (date_fixedzone()) return 0
    k = sprintf("%.0f", t)
    if (k in DateOffCache) return DateOffCache[k]
    r = host_request("TZOFF\t\t" k)
    if (host_error != "") return 0
    r += 0
    DateOffCache[k] = r
    if (++DateOffCacheN > 4096) { delete DateOffCache; DateOffCache[k] = r; DateOffCacheN = 1 }
    return r
}
function date_local(t) {
    if ((t "") == "nan") return t
    return t + date_off(t)
}
function date_utc(t,   r, a) {
    if ((t "") == "nan") return t
    if (date_fixedzone()) return t
    r = host_request("TZLOCAL\t\t" sprintf("%.0f", t))
    if (host_error != "") return t
    split(r, a, " ")
    return t - a[1]
}
function date_now(   r) {
    r = host_request("NOW")
    if (host_error != "") { fail("Error", "clock unavailable"); return "nan" }
    return r + 0
}
function date_pad(n, w) { return sprintf("%0" w "d", n) }
function date_yearstr(y) {
    if (y >= 0) return date_pad(y, 4)
    return "-" date_pad(0 - y, 4)
}
function date_datestr(   ) {
    return DateWdName[DateWd] " " DateMonName[DateMo] " " date_pad(DateD, 2) " " date_yearstr(DateY)
}
function date_timestr(t,   off, a, sign) {
    off = date_off(t)
    sign = off < 0 ? "-" : "+"
    if (off < 0) off = 0 - off
    a = int(off / 3600000)
    return date_pad(DateH, 2) ":" date_pad(DateMi, 2) ":" date_pad(DateS, 2) " GMT" sign date_pad(a, 2) date_pad(int((off - a * 3600000) / 60000), 2) " (" DateTZName ")"
}
function date_tzname() {
    date_fixedzone()
    DateTZName = DateTZ
}
function date_tostring(t,   lt) {
    if ((t "") == "nan") return "Invalid Date"
    date_tzname()
    lt = date_local(t)
    date_split(lt)
    return date_datestr() " " date_timestr(t)
}
function date_todatestring(t,   lt) {
    if ((t "") == "nan") return "Invalid Date"
    lt = date_local(t)
    date_split(lt)
    return date_datestr()
}
function date_totimestring(t,   lt) {
    if ((t "") == "nan") return "Invalid Date"
    date_tzname()
    lt = date_local(t)
    date_split(lt)
    return date_timestr(t)
}
function date_toutcstring(t) {
    if ((t "") == "nan") return "Invalid Date"
    date_split(t)
    return DateWdName[DateWd] ", " date_pad(DateD, 2) " " DateMonName[DateMo] " " date_yearstr(DateY) " " date_pad(DateH, 2) ":" date_pad(DateMi, 2) ":" date_pad(DateS, 2) " GMT"
}
function date_toiso(t,   ys) {
    date_split(t)
    if (DateY >= 0 && DateY <= 9999) ys = date_pad(DateY, 4)
    else if (DateY < 0) ys = "-" date_pad(0 - DateY, 6)
    else ys = "+" date_pad(DateY, 6)
    return ys "-" date_pad(DateMo + 1, 2) "-" date_pad(DateD, 2) "T" date_pad(DateH, 2) ":" date_pad(DateMi, 2) ":" date_pad(DateS, 2) "." date_pad(DateMs, 3) "Z"
}

# ---- parsing ----
function date_digits(s, p, n,   v, i, c) {
    if (p + n - 1 > length(s)) return -1
    v = substr(s, p, n)
    for (i = 1; i <= n; i++) {
        c = substr(v, i, 1)
        if (index("0123456789", c) == 0) return -1
    }
    return v + 0
}
function date_iso(s,   p, c, y, mo, d, h, mi, sec, ms, hast, hastz, off, q, frac, sg, oh, om, t) {
    c = substr(s, 1, 1)
    if (c == "+" || c == "-") {
        y = date_digits(s, 2, 6)
        if (y < 0) return "nan"
        if (c == "-") { if (y == 0) return "nan"; y = 0 - y }
        p = 8
    } else {
        y = date_digits(s, 1, 4)
        if (y < 0) return "nan"
        p = 5
    }
    mo = 1; d = 1
    if (substr(s, p, 1) == "-") {
        mo = date_digits(s, p + 1, 2)
        if (mo < 0) return "nan"
        p += 3
        if (substr(s, p, 1) == "-") {
            d = date_digits(s, p + 1, 2)
            if (d < 0) return "nan"
            p += 3
        }
    }
    h = 0; mi = 0; sec = 0; ms = 0; hast = 0; hastz = 0; off = 0
    if (substr(s, p, 1) == "T") {
        hast = 1
        h = date_digits(s, p + 1, 2)
        if (h < 0 || substr(s, p + 3, 1) != ":") return "nan"
        mi = date_digits(s, p + 4, 2)
        if (mi < 0) return "nan"
        p += 6
        if (substr(s, p, 1) == ":") {
            sec = date_digits(s, p + 1, 2)
            if (sec < 0) return "nan"
            p += 3
            if (substr(s, p, 1) == ".") {
                q = p + 1
                while (q <= length(s) && index("0123456789", substr(s, q, 1)) > 0) q++
                if (q == p + 1) return "nan"
                frac = substr(s, p + 1, q - p - 1) "00"
                ms = substr(frac, 1, 3) + 0
                p = q
            }
        }
        c = substr(s, p, 1)
        if (c == "Z") { hastz = 1; p++ }
        else if (c == "+" || c == "-") {
            oh = date_digits(s, p + 1, 2)
            if (oh < 0 || substr(s, p + 3, 1) != ":") return "nan"
            om = date_digits(s, p + 4, 2)
            if (om < 0) return "nan"
            if (oh > 23 || om > 59) return "nan"
            off = (oh * 60 + om) * 60000
            if (c == "-") off = 0 - off
            hastz = 1
            p += 6
        }
    }
    if (p <= length(s)) return "nan"
    if (mo < 1 || mo > 12 || d < 1 || d > date_dim(y, mo)) return "nan"
    if (h > 24 || mi > 59 || sec > 59) return "nan"
    if (h == 24 && (mi != 0 || sec != 0 || ms != 0)) return "nan"
    t = date_days(y, mo, d) * 86400000 + date_maketime(h, mi, sec, ms)
    if (hastz) t -= off
    else if (hast) t = date_utc(t)
    return date_clip(t)
}
function date_monthidx(w,   i) {
    i = index("janfebmaraprmayjunjulaugsepoctnovdec", substr(w, 1, 3))
    if (length(w) < 3 || i == 0 || (i - 1) % 3 != 0) return -1
    return (i - 1) / 3
}
function date_isweekday(w) {
    w = substr(w, 1, 3)
    return length(w) == 3 && (w == "sun" || w == "mon" || w == "tue" || w == "wed" || w == "thu" || w == "fri" || w == "sat")
}
function date_isdigits(s,   i) {
    if (s == "") return 0
    for (i = 1; i <= length(s); i++) if (index("0123456789", substr(s, i, 1)) == 0) return 0
    return 1
}
function date_yr2(v, d) {
    if (d <= 2) return v < 50 ? v + 2000 : v + 1900
    return v
}
function date_scan1(s, p, maxn,   q, c, ln, v) {
    q = p; ln = 0; c = substr(s, q, 1)
    while (c != "" && index("0123456789", c) > 0 && ln < maxn) {
        q++; ln++; c = substr(s, q, 1)
    }
    if (ln == 0) { DateScanP = p; return -1 }
    DateScanP = q
    return substr(s, p, ln) + 0
}
# W3C-style `YYYY-M-D H:MM[:SS[.fff]][offset]` with space separator.
function date_w3c(s,   sp, dp, tp, n, p, c, y, mo, d, h, mi, sec, ms, q, frac, sg, oh, om, off, hastz, t, nd, c2) {
    sp = index(s, " ")
    if (sp <= 1 || sp >= length(s)) return "nan"
    dp = substr(s, 1, sp - 1); tp = substr(s, sp + 1)
    if (index(tp, " ") > 0) return "nan"
    n = length(dp); p = 1; c = substr(dp, 1, 1)
    if (c == "+" || c == "-") {
        y = date_digits(dp, 2, 6)
        if (y < 0) return "nan"
        if (c == "-") { if (y == 0) return "nan"; y = 0 - y }
        p = 8
    } else {
        y = date_digits(dp, 1, 4)
        if (y < 0) return "nan"
        p = 5
    }
    if (substr(dp, p, 1) != "-") return "nan"
    p++
    mo = date_scan1(dp, p, 2); if (mo < 0) return "nan"; p = DateScanP
    if (substr(dp, p, 1) != "-") return "nan"
    p++
    d = date_scan1(dp, p, 2); if (d < 0) return "nan"; p = DateScanP
    if (p <= n) return "nan"
    n = length(tp); p = 1
    h = date_scan1(tp, p, 2); if (h < 0) return "nan"; p = DateScanP
    if (substr(tp, p, 1) != ":") return "nan"
    p++
    mi = date_scan1(tp, p, 2); if (mi < 0) return "nan"; p = DateScanP
    sec = 0; ms = 0
    if (substr(tp, p, 1) == ":") {
        p++
        sec = date_scan1(tp, p, 2); if (sec < 0) return "nan"; p = DateScanP
        if (substr(tp, p, 1) == ".") {
            p++; q = p
            while (q <= n && index("0123456789", substr(tp, q, 1)) > 0) q++
            if (q == p) return "nan"
            frac = substr(tp, p, q - p) "00"
            ms = substr(frac, 1, 3) + 0
            p = q
        }
    }
    off = 0; hastz = 0; c = substr(tp, p, 1)
    if (c == "Z" || c == "z") { hastz = 1; p++ }
    else if (c == "+" || c == "-") {
        sg = (c == "-") ? -1 : 1
        p++; q = p
        while (q <= n && index("0123456789", substr(tp, q, 1)) > 0) q++
        nd = q - p
        if (nd >= 2 && substr(tp, p + 2, 1) == ":") {
            om = date_digits(tp, p + 3, 2)
            if (om < 0) return "nan"
            oh = substr(tp, p, 2) + 0; p += 5
        }
        else if (nd == 2) { oh = substr(tp, p, 2) + 0; om = 0; p = q }
        else if (nd == 4) { oh = substr(tp, p, 2) + 0; om = substr(tp, p + 2, 2) + 0; p = q }
        else return "nan"
        if (oh > 23 || om > 59) return "nan"
        off = sg * (oh * 60 + om) * 60000
        hastz = 1
    }
    if (p <= n) return "nan"
    if (mo < 1 || mo > 12 || d < 1 || d > date_dim(y, mo)) return "nan"
    if (h > 24 || mi > 59 || sec > 59) return "nan"
    if (h == 24 && (mi != 0 || sec != 0 || ms != 0)) return "nan"
    t = date_days(y, mo, d) * 86400000 + date_maketime(h, mi, sec, ms)
    if (hastz) t -= off
    else t = date_utc(t)
    return date_clip(t)
}
# Date.prototype.toString / toUTCString style strings
function date_legacy(s,   a, i, n, tk, lc, y, mo, d, h, mi, sec, ms, hast, tzset, off, ap, parts, k, m, sg, t, gotd, v) {
    while ((i = index(s, "(")) > 0) {
        k = index(substr(s, i), ")")
        if (k == 0) return "nan"
        s = substr(s, 1, i - 1) " " substr(s, i + k)
    }
    n = split(s, a, /[ ,]+/)
    y = ""; mo = -1; d = ""; h = 0; mi = 0; sec = 0; ms = 0; hast = 0; tzset = 0; off = 0; ap = ""
    for (i = 1; i <= n; i++) {
        tk = a[i]
        if (tk == "") continue
        lc = tolower(tk)
        if (lc ~ /^[a-z]+$/) {
            if (lc == "gmt" || lc == "utc" || lc == "ut" || lc == "z") { tzset = 1; off = 0 }
            else if (lc == "am" || lc == "pm") ap = lc
            else if (mo < 0 && date_monthidx(lc) >= 0) mo = date_monthidx(lc)
            else if (date_isweekday(lc)) continue
            else return "nan"
        } else if ((substr(lc, 1, 3) == "gmt" || substr(lc, 1, 3) == "utc") && (substr(lc, 4, 1) == "+" || substr(lc, 4, 1) == "-") && date_isdigits(substr(lc, 5)) && length(lc) == 8) {
            sg = substr(lc, 4, 1) == "-" ? -1 : 1
            off = sg * (substr(lc, 5, 2) * 60 + substr(lc, 7, 2)) * 60000
            tzset = 1
        } else if (index(tk, ":") > 0) {
            if (hast) return "nan"
            k = split(tk, parts, ":")
            if (k < 2 || k > 3 || !date_isdigits(parts[1]) || !date_isdigits(parts[2])) return "nan"
            h = parts[1] + 0; mi = parts[2] + 0
            if (k == 3) {
                m = index(parts[3], ".")
                if (m > 0) {
                    if (!date_isdigits(substr(parts[3], 1, m - 1)) || !date_isdigits(substr(parts[3], m + 1))) return "nan"
                    sec = substr(parts[3], 1, m - 1) + 0
                    ms = substr(substr(parts[3], m + 1) "00", 1, 3) + 0
                } else {
                    if (!date_isdigits(parts[3])) return "nan"
                    sec = parts[3] + 0
                }
            }
            hast = 1
        } else if (hast && (substr(tk, 1, 1) == "+" || substr(tk, 1, 1) == "-") && date_isdigits(substr(tk, 2)) && length(tk) == 5) {
            sg = substr(tk, 1, 1) == "-" ? -1 : 1
            off = sg * (substr(tk, 2, 2) * 60 + substr(tk, 4, 2)) * 60000
            tzset = 1
        } else if (index(tk, "/") > 0) {
            k = split(tk, parts, "/")
            if (k != 3 || !date_isdigits(parts[1]) || !date_isdigits(parts[2]) || !date_isdigits(parts[3])) return "nan"
            if (mo >= 0 || d != "" || y != "") return "nan"
            m = parts[1] + 0; k = parts[2] + 0; v = parts[3] + 0
            if (m <= 12) {
                mo = m - 1; d = k; y = date_yr2(v, length(parts[3]))
            } else if (m > 31) {
                y = date_yr2(m, length(parts[1])); mo = k - 1; d = v
            } else return "nan"
        } else if (date_isdigits(tk) || ((substr(tk, 1, 1) == "-" || substr(tk, 1, 1) == "+") && date_isdigits(substr(tk, 2)))) {
            v = tk + 0
            if (date_isdigits(tk) && length(tk) <= 2 && d == "" && !(v > 31 && y == "")) d = v
            else if (y == "") {
                if (date_isdigits(tk) && length(tk) <= 2) v = date_yr2(v, length(tk))
                y = v
            } else return "nan"
        } else return "nan"
    }
    if (y == "" || mo < 0) return "nan"
    if (d == "") d = 1
    if (ap != "") {
        if (h < 1 || h > 12) return "nan"
        if (ap == "pm" && h < 12) h += 12
        else if (ap == "am" && h == 12) h = 0
    }
    if (mo < 0 || mo > 11 || d < 1 || d > date_dim(y, mo + 1)) return "nan"
    if (h > 24 || mi > 59 || sec > 59) return "nan"
    t = date_days(y, mo + 1, d) * 86400000 + date_maketime(h, mi, sec, ms)
    if (tzset) t -= off
    else t = date_utc(t)
    return date_clip(t)
}
function date_parse(s,   t) {
    t = date_iso(s)
    if ((t "") != "nan") return t
    t = date_w3c(s)
    if ((t "") != "nan") return t
    return date_legacy(s)
}

# ---- helpers ----
function date_fin(v) {
    return v != NAN && v != PINF && v != NINF
}
# convert JS number id to AWK number or "nan" (non-finite)
function date_arg(v) {
    if (v == NAN || v == PINF || v == NINF) return "nan"
    return N[v]
}
function date_this(self) {
    if (!isobj(self) || Kind[self] != "Date") {
        fail("TypeError", "this is not a Date object")
        return "nan"
    }
    return DateV[self]
}
function date_ordprim(o, hint,   i, names, k, f, r) {
    if (hint == "string") { names[1] = "toString"; names[2] = "valueOf" }
    else { names[1] = "valueOf"; names[2] = "toString" }
    for (i = 1; i <= 2; i++) {
        f = get(o, str(names[i]))
        if (EX) return U
        if (T[f] == "function") {
            r = invoke(f, o, 0)
            if (EX) return U
            if (!isobj(r)) return r
        }
    }
    return fail("TypeError", "cannot convert object to primitive value")
}
function date_new(nt, tv,   o) {
    o = obj(ordinary_proto(nt, "Date.prototype"), "Date")
    if (EX) return U
    DateV[o] = tv
    return o
}

function date_init(   d, proto, i, n, a, nm, f) {
    DateMonName[0] = "Jan"; DateMonName[1] = "Feb"; DateMonName[2] = "Mar"; DateMonName[3] = "Apr"
    DateMonName[4] = "May"; DateMonName[5] = "Jun"; DateMonName[6] = "Jul"; DateMonName[7] = "Aug"
    DateMonName[8] = "Sep"; DateMonName[9] = "Oct"; DateMonName[10] = "Nov"; DateMonName[11] = "Dec"
    DateWdName[0] = "Sun"; DateWdName[1] = "Mon"; DateWdName[2] = "Tue"; DateWdName[3] = "Wed"
    DateWdName[4] = "Thu"; DateWdName[5] = "Fri"; DateWdName[6] = "Sat"
    d = ctor("Date", 7)
    proto = I[R, "Date.prototype"]
    method(d, "now", "Date.now", 0)
    method(d, "parse", "Date.parse", 1)
    method(d, "UTC", "Date.UTC", 7)
    n = split("getDate:0 getDay:0 getFullYear:0 getHours:0 getMilliseconds:0 getMinutes:0 getMonth:0 getSeconds:0 getTime:0 getTimezoneOffset:0 getUTCDate:0 getUTCDay:0 getUTCFullYear:0 getUTCHours:0 getUTCMilliseconds:0 getUTCMinutes:0 getUTCMonth:0 getUTCSeconds:0 getYear:0 setDate:1 setFullYear:3 setHours:4 setMilliseconds:1 setMinutes:3 setMonth:2 setSeconds:2 setTime:1 setUTCDate:1 setUTCFullYear:3 setUTCHours:4 setUTCMilliseconds:1 setUTCMinutes:3 setUTCMonth:2 setUTCSeconds:2 setYear:1 toDateString:0 toISOString:0 toJSON:1 toLocaleDateString:0 toLocaleString:0 toLocaleTimeString:0 toString:0 toTimeString:0 toUTCString:0 valueOf:0", a, " ")
    for (i = 1; i <= n; i++) {
        nm = a[i]
        sub(/:.*/, "", nm)
        method(proto, nm, "Date." nm, substr(a[i], length(nm) + 2) + 0)
    }
    method(proto, "toTemporalInstant", "Date.toTemporalInstant", 0)
    f = get(proto, str("toUTCString"))
    define(proto, str("toGMTString"), f, "wc")
    f = native("Date.@@toPrimitive", "[Symbol.toPrimitive]", 1)
    define(proto, W["toPrimitive"], f, "c")
    temporal_init()
}

function date_call(name, self, argc, base, construct) {
    if (name == "Date") return date_ctor(self, argc, base, construct)
    if (substr(name, 1, 5) == "Date.") return date_member(substr(name, 6), self, argc, base)
    if (substr(name, 1, 9) == "Temporal.") return temporal_call(name, self, argc, base, construct)
    return 0
}

function date_ctor(self, argc, base, construct,   v, i, tv, p, a, y, yi) {
    if (!construct) {
        tv = date_now()
        if (EX) return U
        return str(date_tostring(tv))
    }
    if (argc == 0) {
        tv = date_now()
        if (EX) return U
    } else if (argc == 1) {
        v = arg(base, argc, 1)
        if (T[v] == "number") {
            if (v == NAN || v == PINF || v == NINF) tv = "nan"
            else if (N[v] > 8.64e15 || N[v] < -8.64e15) tv = "nan"
            else tv = date_trunc(N[v])
        } else if (isobj(v) && Kind[v] == "Date") tv = DateV[v]
        else {
            p = primitive(v, "default")
            if (EX) return U
            if (T[p] == "string") tv = date_parse(text(p))
            else {
                p = tonum(p)
                if (EX) return U
                tv = date_clip(date_arg(p))
            }
        }
    } else {
        for (i = 1; i <= 7; i++) {
            if (i <= argc) {
                v = tonum(arg(base, argc, i))
                if (EX) return U
                a[i] = date_arg(v)
            } else a[i] = (i == 3 ? 1 : 0)
        }
        y = a[1]
        if ((y "") != "nan") {
            yi = date_trunc(y)
            if (yi >= 0 && yi <= 99) y = 1900 + yi
        }
        tv = date_makedate(date_makeday(y, a[2], a[3]), date_maketime4(a[4], a[5], a[6], a[7]))
        tv = date_clip(date_utc(tv))
    }
    return date_new(construct, tv)
}
function date_maketime4(h, m, s, ms) {
    if ((h "") == "nan" || (m "") == "nan" || (s "") == "nan" || (ms "") == "nan") return "nan"
    return date_maketime(h, m, s, ms)
}
function date_makeday3(y, m, d) {
    if ((y "") == "nan" || (m "") == "nan" || (d "") == "nan") return "nan"
    return date_makeday(y, m, d)
}

# field index: 0 year,1 month,2 date,3 hours,4 minutes,5 seconds,6 ms
function date_setter(name, self, argc, base,   t, utc, f, mx, i, v, a, n, cur, tt, day, tm, fld) {
    t = date_this(self)
    if (EX) return U
    utc = (substr(name, 4, 3) == "UTC")
    f = utc ? substr(name, 7) : substr(name, 4)
    if (f == "FullYear") { fld = 0; mx = 3 }
    else if (f == "Month") { fld = 1; mx = 2 }
    else if (f == "Date") { fld = 2; mx = 1 }
    else if (f == "Hours") { fld = 3; mx = 4 }
    else if (f == "Minutes") { fld = 4; mx = 3 }
    else if (f == "Seconds") { fld = 5; mx = 2 }
    else { fld = 6; mx = 1 }
    n = argc < mx ? argc : mx
    if (n < 1) n = 1
    for (i = 1; i <= n; i++) {
        v = tonum(arg(base, argc, i))
        if (EX) return U
        a[i] = date_arg(v)
    }
    if ((t "") == "nan") {
        if (fld != 0) return NAN
        t = 0
    } else if (!utc) t = date_local(t)
    date_split(t)
    cur[0] = DateY; cur[1] = DateMo; cur[2] = DateD; cur[3] = DateH; cur[4] = DateMi; cur[5] = DateS; cur[6] = DateMs
    for (i = 1; i <= n; i++) cur[fld + i - 1] = a[i]
    day = date_makeday3(cur[0], cur[1], cur[2])
    tm = date_maketime4(cur[3], cur[4], cur[5], cur[6])
    tt = date_makedate(day, tm)
    if (!utc) tt = date_utc(tt)
    tt = date_clip(tt)
    DateV[self] = tt
    return date_ret(tt)
}

function date_getter(name, t,   utc, f) {
    utc = (substr(name, 4, 3) == "UTC")
    f = utc ? substr(name, 7) : substr(name, 4)
    if ((t "") == "nan") return NAN
    if (!utc) t = date_local(t)
    date_split(t)
    if (f == "FullYear") return num(DateY)
    if (f == "Year") return num(DateY - 1900)
    if (f == "Month") return num(DateMo)
    if (f == "Date") return num(DateD)
    if (f == "Day") return num(DateWd)
    if (f == "Hours") return num(DateH)
    if (f == "Minutes") return num(DateMi)
    if (f == "Seconds") return num(DateS)
    return num(DateMs)
}

function date_member(name, self, argc, base,   t, v, i, a, y, yi, f, tv, o, hint) {
    if (name == "now") {
        tv = date_now()
        if (EX) return U
        return num(tv)
    }
    if (name == "parse") {
        v = tostr(arg(base, argc, 1))
        if (EX) return U
        return date_ret(date_parse(text(v)))
    }
    if (name == "UTC") {
        for (i = 1; i <= 7; i++) {
            if (i <= argc) {
                v = tonum(arg(base, argc, i))
                if (EX) return U
                a[i] = date_arg(v)
            } else a[i] = (i == 1 ? "nan" : (i == 3 ? 1 : 0))
        }
        y = a[1]
        if ((y "") != "nan") {
            yi = date_trunc(y)
            if (yi >= 0 && yi <= 99) y = 1900 + yi
        }
        return date_ret(date_clip(date_makedate(date_makeday3(y, a[2], a[3]), date_maketime4(a[4], a[5], a[6], a[7]))))
    }
    if (name == "@@toPrimitive") {
        if (!isobj(self)) return fail("TypeError", "Date.prototype[Symbol.toPrimitive] called on non-object")
        hint = arg(base, argc, 1)
        if (T[hint] != "string") return fail("TypeError", "invalid hint")
        hint = text(hint)
        if (hint == "string" || hint == "default") return date_ordprim(self, "string")
        if (hint == "number") return date_ordprim(self, "number")
        return fail("TypeError", "invalid hint")
    }
    if (name == "toJSON") {
        o = ob_toobject(self)
        if (EX) return U
        tv = primitive(o, "number")
        if (EX) return U
        if (T[tv] == "number" && !date_fin(tv)) return NIL
        f = get(o, str("toISOString"))
        if (EX) return U
        if (T[f] != "function") return fail("TypeError", "toISOString is not a function")
        return invoke(f, o, 0)
    }
    if (name == "setTime") {
        if (!isobj(self) || Kind[self] != "Date") {
            fail("TypeError", "this is not a Date object")
            return U
        }
        v = arg(base, argc, 1)
        if (T[v] == "number") {
            if (v == NAN || v == PINF || v == NINF || N[v] > 8.64e15 || N[v] < -8.64e15) {
                DateV[self] = "nan"
                return NAN
            }
            t = N[v]
            if (t == int(t)) {
                if (t == 0) { DateV[self] = 0; return v_zero }
                DateV[self] = t
                return v
            }
            t = date_trunc(t)
            DateV[self] = t
            return num(t)
        }
        v = tonum(v)
        if (EX) return U
        DateV[self] = date_clip(date_arg(v))
        t = DateV[self]
        if ((t "") == "nan") return NAN
        return num(t)
    }
    if (name == "setYear") {
        t = date_this(self)
        if (EX) return U
        v = tonum(arg(base, argc, 1))
        if (EX) return U
        y = date_arg(v)
        if ((y "") == "nan") { DateV[self] = "nan"; return NAN }
        yi = date_trunc(y)
        if (yi >= 0 && yi <= 99) yi += 1900
        if ((t "") == "nan") t = 0
        else t = date_local(t)
        date_split(t)
        t = date_makedate(date_makeday(yi, DateMo, DateD), t - date_fdiv(t, 86400000) * 86400000)
        DateV[self] = date_clip(date_utc(t))
        return date_ret(DateV[self])
    }
    if (name == "getTimezoneOffset") {
        if (!isobj(self) || Kind[self] != "Date") {
            fail("TypeError", "this is not a Date object")
            return U
        }
        t = DateV[self]
        if ((t "") == "nan") return NAN
        if (date_fixedzone()) return v_zero
        return num(0 - date_off(t) / 60000)
    }
    if (substr(name, 1, 3) == "set") return date_setter(name, self, argc, base)
    t = date_this(self)
    if (EX) return U
    if (name == "getTime" || name == "valueOf") return date_ret(t)
    if (substr(name, 1, 3) == "get") return date_getter(name, t)
    if (name == "toString" || name == "toLocaleString") return str(date_tostring(t))
    if (name == "toDateString" || name == "toLocaleDateString") return str(date_todatestring(t))
    if (name == "toTimeString" || name == "toLocaleTimeString") return str(date_totimestring(t))
    if (name == "toUTCString") return str(date_toutcstring(t))
    if (name == "toTemporalInstant") {
        if ((t "") == "nan") return fail("RangeError", "Invalid time value")
        v = date_floor(t / 1000)
        return temporal_mkinst(v, (t - v * 1000) * 1000000, 0)
    }
    if (name == "toISOString") {
        if ((t "") == "nan") return fail("RangeError", "invalid time value")
        return str(date_toiso(t))
    }
    return 0
}
