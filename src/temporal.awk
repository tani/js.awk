
# =====================================================================
# Temporal
# Scratch registers: TqY TqMo TqD (ISO date), TqH TqMi TqS TqMl TqMc TqNa (time),
# TqSec TqNs (epoch seconds + ns 0..999999999), TdS TdN (time duration seconds + ns).
# Slots: Kind[o]="Temporal.<Class>"; TpY TpMo TpD, TpH TpMi TpS TpMl TpMc TpNa,
# TpSec TpNs, TpTz (zone id), TpDur[o,1..10] (years..nanoseconds).
# Records are space separated strings: date "y m d"; time "h mi s ms us ns";
# duration "y mo w d h mi s ms us ns".
# =====================================================================

function temporal_init(   t, n, a, i, k, c, cls, names, f, g, proto, tn, nm, ln, getters, ng) {
    TpRank["nanosecond"] = 0; TpRank["microsecond"] = 1; TpRank["millisecond"] = 2
    TpRank["second"] = 3; TpRank["minute"] = 4; TpRank["hour"] = 5; TpRank["day"] = 6
    TpRank["week"] = 7; TpRank["month"] = 8; TpRank["year"] = 9; TpRank["auto"] = 10
    TpRankName[0] = "nanosecond"; TpRankName[1] = "microsecond"; TpRankName[2] = "millisecond"
    TpRankName[3] = "second"; TpRankName[4] = "minute"; TpRankName[5] = "hour"; TpRankName[6] = "day"
    TpRankName[7] = "week"; TpRankName[8] = "month"; TpRankName[9] = "year"
    for (i = 0; i <= 9; i++) {
        TpUnitMap[TpRankName[i]] = TpRankName[i]
        TpUnitMap[TpRankName[i] "s"] = TpRankName[i]
    }
    TpUnitMap["auto"] = "auto"
    TpUnitNs["nanosecond"] = 1; TpUnitNs["microsecond"] = 1000; TpUnitNs["millisecond"] = 1000000
    TpDurName[1] = "years"; TpDurName[2] = "months"; TpDurName[3] = "weeks"; TpDurName[4] = "days"
    TpDurName[5] = "hours"; TpDurName[6] = "minutes"; TpDurName[7] = "seconds"
    TpDurName[8] = "milliseconds"; TpDurName[9] = "microseconds"; TpDurName[10] = "nanoseconds"
    TpModes = " ceil floor trunc expand halfCeil halfFloor halfExpand halfTrunc halfEven "
    TpMonName[1] = "M01"
    TpNow = ""
    # namespace
    t = obj(I[R, "Object.prototype"], "Object")
    I[R, "Temporal"] = t
    define(t, W["toStringTag"], str("Temporal"), "c")
    define(Global[R], str("Temporal"), t, "wc")
    # Temporal.Now
    n = obj(I[R, "Object.prototype"], "Object")
    define(n, W["toStringTag"], str("Temporal.Now"), "c")
    define(t, str("Now"), n, "wc")
    method(n, "instant", "Temporal.Now.instant", 0)
    method(n, "plainDateTimeISO", "Temporal.Now.plainDateTimeISO", 0)
    method(n, "plainDateISO", "Temporal.Now.plainDateISO", 0)
    method(n, "plainTimeISO", "Temporal.Now.plainTimeISO", 0)
    method(n, "timeZoneId", "Temporal.Now.timeZoneId", 0)
    method(n, "zonedDateTimeISO", "Temporal.Now.zonedDateTimeISO", 0)
    # classes: name | ctor length | statics | methods | getters
    temporal_class(t, "Instant", 1, "from:1 fromEpochMilliseconds:1 fromEpochNanoseconds:1 compare:2", "add:1 subtract:1 until:1 since:1 round:1 equals:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0 toZonedDateTimeISO:1", "epochMilliseconds epochNanoseconds")
    temporal_class(t, "PlainDate", 3, "from:1 compare:2", "toPlainYearMonth:0 toPlainMonthDay:0 add:1 subtract:1 with:1 withCalendar:1 until:1 since:1 equals:1 toPlainDateTime:0 toZonedDateTime:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0", "calendarId era eraYear year month monthCode day dayOfWeek dayOfYear weekOfYear yearOfWeek daysInWeek daysInMonth daysInYear monthsInYear inLeapYear")
    temporal_class(t, "PlainTime", 0, "from:1 compare:2", "add:1 subtract:1 with:1 until:1 since:1 round:1 equals:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0", "hour minute second millisecond microsecond nanosecond")
    temporal_class(t, "PlainDateTime", 3, "from:1 compare:2", "with:1 withPlainTime:0 withCalendar:1 add:1 subtract:1 until:1 since:1 round:1 equals:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0 toZonedDateTime:1 toPlainDate:0 toPlainTime:0", "calendarId era eraYear year month monthCode day hour minute second millisecond microsecond nanosecond dayOfWeek dayOfYear weekOfYear yearOfWeek daysInWeek daysInMonth daysInYear monthsInYear inLeapYear")
    temporal_class(t, "PlainYearMonth", 2, "from:1 compare:2", "with:1 add:1 subtract:1 until:1 since:1 equals:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0 toPlainDate:1", "calendarId era eraYear year month monthCode daysInYear daysInMonth monthsInYear inLeapYear")
    temporal_class(t, "PlainMonthDay", 2, "from:1", "with:1 equals:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0 toPlainDate:1", "calendarId monthCode day")
    temporal_class(t, "ZonedDateTime", 2, "from:1 compare:2", "with:1 withPlainTime:0 withTimeZone:1 withCalendar:1 add:1 subtract:1 until:1 since:1 round:1 equals:1 startOfDay:0 getTimeZoneTransition:1 toInstant:0 toString:0 toLocaleString:0 toJSON:0 valueOf:0 toPlainDate:0 toPlainTime:0 toPlainDateTime:0", "calendarId timeZoneId era eraYear year month monthCode day hour minute second millisecond microsecond nanosecond epochMilliseconds epochNanoseconds dayOfWeek dayOfYear weekOfYear yearOfWeek hoursInDay daysInWeek daysInMonth daysInYear monthsInYear inLeapYear offsetNanoseconds offset")
    temporal_class(t, "Duration", 0, "from:1 compare:2", "with:1 negated:0 abs:0 add:1 subtract:1 round:1 total:1 toString:0 toLocaleString:0 toJSON:0 valueOf:0", "years months weeks days hours minutes seconds milliseconds microseconds nanoseconds sign blank")
    # PlainDate/PlainDateTime: toString of ctor lengths (Duration 0 args, 10 allowed)
    define(I[R, "Temporal.PlainDateTime"], str("length"), num(3), "c")
    define(I[R, "Temporal.PlainTime"], str("length"), num(0), "c")
}

function temporal_class(ns, cls, clen, statics, methods, getters,   f, proto, a, n, i, nm, k, g, full) {
    full = "Temporal." cls
    f = native(full, cls, clen)
    proto = obj(I[R, "Object.prototype"], "Object")
    I[R, full] = f
    I[R, full ".prototype"] = proto
    define(f, str("prototype"), proto, "")
    define(proto, str("constructor"), f, "wc")
    define(proto, W["toStringTag"], str(full), "c")
    define(ns, str(cls), f, "wc")
    n = split(statics, a, " ")
    for (i = 1; i <= n; i++) {
        nm = a[i]; sub(/:.*/, "", nm)
        method(f, nm, full "." nm, substr(a[i], length(nm) + 2) + 0)
    }
    n = split(methods, a, " ")
    for (i = 1; i <= n; i++) {
        nm = a[i]; sub(/:.*/, "", nm)
        method(proto, nm, full "." nm, substr(a[i], length(nm) + 2) + 0)
    }
    n = split(getters, a, " ")
    for (i = 1; i <= n; i++) {
        g = native(full ".get." a[i], "get " a[i], 0)
        accessor(proto, str(a[i]), g, U, "c")
    }
}

# ---- small numeric / option helpers ----
function temporal_mag(s, n) {
    # magnitude of a (s, n) time duration; leaves TdS,TdN as non-negative magnitude
    if (s < 0) {
        if (n > 0) { TdS = 0 - s - 1; TdN = 1000000000 - n }
        else { TdS = 0 - s; TdN = 0 }
    } else { TdS = s; TdN = n }
}
function temporal_tdnorm(s, n,   q) {
    q = date_fdiv(n, 1000000000)
    TdS = s + q
    TdN = DateR
}
# Truncate to whole seconds. For large components, split at a multiple
# of 2^22 seconds so the low part and its quotient remain exact.
function temporal_wholesec(v, scale,   low) {
    if (v > -9007199254740992 && v < 9007199254740992) return int(v / scale)
    low = v % (scale * 4194304)
    return (v - low) / scale + int(low / scale)
}
# time duration from components (h, m, s, ms, us, ns), result in TdS,TdN
function temporal_tdfrom(h, m, s, ms, us, ns,   sec, nn) {
    sec = h * 3600 + m * 60 + s
    sec += temporal_wholesec(ms, 1000) + temporal_wholesec(us, 1000000) + temporal_wholesec(ns, 1000000000)
    nn = (ms % 1000) * 1000000 + (us % 1000000) * 1000 + (ns % 1000000000)
    temporal_tdnorm(sec, nn)
}
function temporal_tdsign(s, n) {
    if (s < 0) return -1
    if (s > 0 || n > 0) return 1
    return 0
}
function temporal_tdcmp(s1, n1, s2, n2) {
    if (s1 != s2) return s1 < s2 ? -1 : 1
    if (n1 != n2) return n1 < n2 ? -1 : 1
    return 0
}
function temporal_fmt(x) {
    return sprintf("%.0f", x)
}
function temporal_isint(x) {
    return x == date_floor(x)
}
# ToIntegerWithTruncation: returns AWK integer; sets EX on failure
function temporal_int(v,   p) {
    p = tonum(v)
    if (EX) return 0
    if (p == NAN || p == PINF || p == NINF) { fail("RangeError", "value must be a finite number"); return 0 }
    return date_trunc(N[p])
}
function temporal_intif(v,   p) {
    p = tonum(v)
    if (EX) return 0
    if (p == NAN || p == PINF || p == NINF) { fail("RangeError", "value must be a finite integer"); return 0 }
    if (!temporal_isint(N[p])) { fail("RangeError", "value must be an integer"); return 0 }
    return N[p] + 0
}
function temporal_posint(v,   x) {
    x = temporal_int(v)
    if (EX) return 0
    if (x < 1) { fail("RangeError", "value must be positive"); return 0 }
    return x
}
function temporal_primstr(v,   p) {
    p = primitive(v, "string")
    if (EX) return ""
    if (T[p] != "string") { fail("TypeError", "value must be a string"); return "" }
    return text(p)
}
function temporal_getstr(o, k,   v) {
    v = get(o, str(k))
    if (EX) return ""
    return text(tostr(v))
}
function temporal_istype(o, cls) {
    return isobj(o) && Kind[o] == "Temporal." cls
}
function temporal_isany(o,   k) {
    if (!isobj(o)) return 0
    k = Kind[o]
    return substr(k, 1, 9) == "Temporal." && k != "Temporal.Duration" ? 1 : (k == "Temporal.Duration")
}

# ---- options ----
# GetOptionsObject: returns 0 for undefined, object id, or sets EX
function temporal_optobj(v) {
    if (v == U || v == "") return 0   # "" = AWK parameter omitted by an internal caller
    if (isobj(v)) return v
    fail("TypeError", "options must be an object")
    return 0
}
function temporal_opt(opts, k) {
    if (!opts) return U
    return get(opts, str(k))
}
function temporal_overflow(opts,   v, s) {
    v = temporal_opt(opts, "overflow")
    if (EX || v == U) return "constrain"
    s = text(tostr(v))
    if (EX) return ""
    if (s != "constrain" && s != "reject") { fail("RangeError", "invalid overflow option"); return "" }
    return s
}
function temporal_roundmode(opts, fallback,   v, s) {
    v = temporal_opt(opts, "roundingMode")
    if (EX || v == U) return fallback
    s = text(tostr(v))
    if (EX) return ""
    if (index(TpModes, " " s " ") == 0) { fail("RangeError", "invalid roundingMode"); return "" }
    return s
}
function temporal_roundinc(opts,   v, x) {
    v = temporal_opt(opts, "roundingIncrement")
    if (EX || v == U) return 1
    x = temporal_int(v)
    if (EX) return 0
    if (x < 1 || x > 1000000000) { fail("RangeError", "roundingIncrement out of range"); return 0 }
    return x
}
# unit option; dflt "" = unset, "!" = required.  Returns singular unit, "auto" or "".
function temporal_unitopt(opts, k, dflt,   v, s) {
    v = temporal_opt(opts, k)
    if (EX) return ""
    if (v == U) {
        if (dflt == "!") fail("RangeError", k " is required")
        return dflt == "!" ? "" : dflt
    }
    s = text(tostr(v))
    if (EX) return ""
    if (!(s in TpUnitMap)) { fail("RangeError", "invalid unit " s); return "" }
    return TpUnitMap[s]
}
# group: "date" | "time" | "datetime"
function temporal_unitcheck(u, group, autook) {
    if (u == "") return 1
    if (u == "auto") {
        if (autook) return 1
        fail("RangeError", "invalid unit auto"); return 0
    }
    if (group == "date" && TpRank[u] < 6) { fail("RangeError", "invalid unit " u); return 0 }
    if (group == "time" && TpRank[u] > 5) { fail("RangeError", "invalid unit " u); return 0 }
    return 1
}
function temporal_larger(a, b) {
    return TpRank[a] >= TpRank[b] ? a : b
}
# maximum increment (exclusive of dividend) for a unit, 0 when unbounded
function temporal_maxdiv(u) {
    if (u == "hour") return 24
    if (u == "minute" || u == "second") return 60
    if (u == "millisecond" || u == "microsecond" || u == "nanosecond") return 1000
    return 0
}
function temporal_valinc(inc, dividend, inclusive,   mx) {
    mx = inclusive ? dividend : dividend - 1
    if (inc > mx) { fail("RangeError", "roundingIncrement too large"); return 0 }
    if (dividend % inc != 0) { fail("RangeError", "roundingIncrement does not divide evenly"); return 0 }
    return 1
}
function temporal_roundq(q, cmp, hasrem, neg, mode) {
    if (!hasrem) return q
    if (mode == "ceil") return q + 1
    if (mode == "floor") return q
    if (mode == "trunc") return neg ? q + 1 : q
    if (mode == "expand") return neg ? q : q + 1
    if (cmp > 0) return q + 1
    if (cmp < 0) return q
    if (mode == "halfCeil") return q + 1
    if (mode == "halfFloor") return q
    if (mode == "halfTrunc") return neg ? q + 1 : q
    if (mode == "halfExpand") return neg ? q : q + 1
    return (q - 2 * date_floor(q / 2) == 0) ? q : q + 1
}
function temporal_negmode(m) {
    if (m == "ceil") return "floor"
    if (m == "floor") return "ceil"
    if (m == "halfCeil") return "halfFloor"
    if (m == "halfFloor") return "halfCeil"
    return m
}
# round a time duration (s, n) to multiples of inc*unit (unit second or larger up to day, or sub-second)
# result in TdS, TdN
function temporal_roundtd(s, n, inc, unit, mode, aspos,   u, q, r, c, neg, m, hasrem, res, nn) {
    neg = aspos ? 0 : (s < 0)
    if (unit == "day" || unit == "hour" || unit == "minute" || unit == "second") {
        u = inc * (unit == "day" ? 86400 : (unit == "hour" ? 3600 : (unit == "minute" ? 60 : 1)))
        q = date_fdiv(s, u); r = DateR
        hasrem = (r != 0 || n != 0)
        c = 2 * r - u
        if (c <= -2) c = -1
        else if (c >= 1) c = 1
        else if (c == 0) c = (n == 0 ? 0 : 1)
        else c = (2 * n < 1000000000 ? -1 : (2 * n == 1000000000 ? 0 : 1))
        res = temporal_roundq(q, c, hasrem, neg, mode)
        TdS = res * u; TdN = 0
        return
    }
    m = inc * TpUnitNs[unit]
    if (m > 1000000000) { temporal_roundpair_big(s, n, m, mode, aspos); return }
    q = date_fdiv(n, m); r = DateR
    hasrem = (r != 0)
    c = 2 * r < m ? -1 : (2 * r == m ? 0 : 1)
    res = temporal_roundq(q, c, hasrem, neg, mode)
    temporal_tdnorm(s, res * m)
}
function temporal_roundpair_big(s, n, m, mode, aspos,   sg, digs, absid, den, q, r, qa, ra, rval, hasrem, rfloor, c, neg, qbase, qpar, delta, outmag, one, prod, pstr, L, secstr, nsstr, secval, nsval) {
    sg = temporal_tdsign(s, n)
    if (sg == 0) { TdS = 0; TdN = 0; return }
    temporal_mag(s, n)
    digs = sprintf("%.0f", TdS) sprintf("%09.0f", TdN)
    absid = big_parse(digs)
    den = big_small(m)
    BigTmp = 0
    q = big_tmp(); r = big_tmp()
    big_divmag(absid, den, q, r)
    qa = big_make(q); ra = big_make(r)
    rval = big_text(ra) + 0
    hasrem = (rval != 0)
    rfloor = (sg < 0 && hasrem) ? m - rval : rval
    c = 2 * rfloor < m ? -1 : (2 * rfloor == m ? 0 : 1)
    neg = aspos ? 0 : (sg < 0)
    if (sg > 0) qbase = qa
    else qbase = hasrem ? temporal_bigadd2(qa, big_small(1)) : qa
    qpar = BigN[qbase] ? BigL[qbase, 1] % 2 : 0
    if (!hasrem) delta = 0
    else if (mode == "ceil") delta = 1
    else if (mode == "floor") delta = 0
    else if (mode == "trunc") delta = neg ? 1 : 0
    else if (mode == "expand") delta = neg ? 0 : 1
    else if (c > 0) delta = 1
    else if (c < 0) delta = 0
    else if (mode == "halfCeil") delta = 1
    else if (mode == "halfFloor") delta = 0
    else if (mode == "halfTrunc") delta = neg ? 1 : 0
    else if (mode == "halfExpand") delta = neg ? 0 : 1
    else delta = (qpar == 0) ? 0 : 1
    if (sg > 0) outmag = delta ? temporal_bigadd2(qa, big_small(1)) : qbase
    else outmag = delta ? temporal_bigsub2(qbase, big_small(1)) : qbase
    if (big_iszero(outmag)) { TdS = 0; TdN = 0; return }
    prod = temporal_bigmul2(outmag, den)
    pstr = big_text(prod)
    L = length(pstr)
    if (L <= 9) { secstr = "0"; nsval = pstr + 0 }
    else { secstr = substr(pstr, 1, L - 9); nsval = substr(pstr, L - 8) + 0 }
    secval = secstr + 0
    if (sg < 0) {
        if (nsval > 0) { TdS = 0 - secval - 1; TdN = 1000000000 - nsval }
        else { TdS = 0 - secval; TdN = 0 }
    } else { TdS = secval; TdN = nsval }
}
# round a non-negative nanosecond count (time of day) to multiples of m
function temporal_roundns(x, m, mode,   q, r, c) {
    q = date_fdiv(x, m); r = DateR
    c = 2 * r < m ? -1 : (2 * r == m ? 0 : 1)
    return temporal_roundq(q, c, r != 0, 0, mode) * m
}

# ---- ISO calendar arithmetic ----
function temporal_dim(y, m) { return date_dim(y, m) }
function temporal_validdate(y, m, d) {
    return m >= 1 && m <= 12 && d >= 1 && d <= date_dim(y, m)
}
# epoch day <-> date; sets TqY TqMo TqD
function temporal_fromdays(z) {
    date_civil(z)
    TqY = DateCY; TqMo = DateCM; TqD = DateCD
}
function temporal_dayswithin(z) {
    return z >= -100000001 && z <= 100000000
}
# ISODateWithinLimits (date at noon)
function temporal_datewithin(y, m, d) {
    if (y > 300000 || y < -300000) return 0
    return temporal_dayswithin(date_days(y, m, d))
}
function temporal_ymwithin(y, m) {
    if (y < -271821 || y > 275760) return 0
    if (y == -271821 && m < 4) return 0
    if (y == 275760 && m > 9) return 0
    return 1
}
function temporal_tod(h, mi, s, ml, mc, na) {
    return ((h * 60 + mi) * 60 + s) * 1000000000 + ml * 1000000 + mc * 1000 + na
}
function temporal_datetimewithin(y, m, d, h, mi, s, ml, mc, na,   z) {
    if (y > 300000 || y < -300000) return 0
    z = date_days(y, m, d)
    if (z > 100000000 || z < -100000001) return 0
    if (z == -100000001) return temporal_tod(h, mi, s, ml, mc, na) > 0
    return 1
}
# split time-of-day ns (0 <= x < 8.64e13) into registers
function temporal_todsplit(x,   t) {
    TqH = int(x / 3600000000000); x -= TqH * 3600000000000
    TqMi = int(x / 60000000000); x -= TqMi * 60000000000
    TqS = int(x / 1000000000); x -= TqS * 1000000000
    TqMl = int(x / 1000000); x -= TqMl * 1000000
    TqMc = int(x / 1000); TqNa = x - TqMc * 1000
}
# Regulate date: sets TqY TqMo TqD; returns 0 and throws RangeError on failure
function temporal_regdate(y, m, d, overflow) {
    if (overflow == "reject") {
        if (!temporal_validdate(y, m, d)) { fail("RangeError", "invalid date"); return 0 }
    } else {
        if (m < 1) m = 1
        if (m > 12) m = 12
        if (d < 1) d = 1
        if (d > date_dim(y, m)) d = date_dim(y, m)
    }
    TqY = y; TqMo = m; TqD = d
    return 1
}
function temporal_regtime(h, mi, s, ml, mc, na, overflow,   bad) {
    bad = (h < 0 || h > 23 || mi < 0 || mi > 59 || s < 0 || s > 59 || ml < 0 || ml > 999 || mc < 0 || mc > 999 || na < 0 || na > 999)
    if (overflow == "reject") {
        if (bad) { fail("RangeError", "invalid time"); return 0 }
    } else {
        if (h < 0) h = 0; if (h > 23) h = 23
        if (mi < 0) mi = 0; if (mi > 59) mi = 59
        if (s < 0) s = 0; if (s > 59) s = 59
        if (ml < 0) ml = 0; if (ml > 999) ml = 999
        if (mc < 0) mc = 0; if (mc > 999) mc = 999
        if (na < 0) na = 0; if (na > 999) na = 999
    }
    TqH = h; TqMi = mi; TqS = s; TqMl = ml; TqMc = mc; TqNa = na
    return 1
}
# balance year/month (month may be any integer): sets TqY TqMo
function temporal_balym(y, m,   q) {
    q = date_floor((m - 1) / 12)
    TqY = y + q
    TqMo = m - q * 12
}
# add duration date fields to a date: y m d + (years, months, weeks, days)
function temporal_adddate(y, m, d, years, months, weeks, days, overflow,   dd) {
    temporal_balym(y + years, m + months)
    if (!temporal_regdate(TqY, TqMo, d, overflow)) return 0
    dd = date_days(TqY, TqMo, TqD) + weeks * 7 + days
    if (!temporal_dayswithin(dd) && dd != -100000001) { fail("RangeError", "date out of range"); return 0 }
    temporal_fromdays(dd)
    if (!temporal_datewithin(TqY, TqMo, TqD)) { fail("RangeError", "date out of range"); return 0 }
    return 1
}
function temporal_cmpdate(y1, m1, d1, y2, m2, d2) {
    if (y1 != y2) return y1 < y2 ? -1 : 1
    if (m1 != m2) return m1 < m2 ? -1 : 1
    if (d1 != d2) return d1 < d2 ? -1 : 1
    return 0
}
function temporal_surpass(sign, y1, m1, d1, y2, m2, d2) {
    if (y1 != y2) return sign * (y1 - y2) > 0
    if (m1 != m2) return sign * (m1 - m2) > 0
    if (d1 != d2) return sign * (d1 - d2) > 0
    return 0
}
# difference between two ISO dates, record "years months weeks days"
function temporal_diffdate(y1, m1, d1, y2, m2, d2, largest,   sign, yrs, mos, cy, cm, wks, dys, ty, tm, cd) {
    sign = 0 - temporal_cmpdate(y1, m1, d1, y2, m2, d2)
    if (sign == 0) return "0 0 0 0"
    yrs = 0; mos = 0
    if (largest == "year" || largest == "month") {
        cy = y2 - y1
        if (cy != 0) cy -= sign
        while (!temporal_surpass(sign, y1 + cy, m1, d1, y2, m2, d2)) { yrs = cy; cy += sign }
        cm = sign
        temporal_balym(y1 + yrs, m1 + cm)
        while (!temporal_surpass(sign, TqY, TqMo, d1, y2, m2, d2)) {
            mos = cm; cm += sign
            temporal_balym(y1 + yrs, m1 + cm)
        }
        if (largest == "month") { mos += yrs * 12; yrs = 0 }
    }
    temporal_balym(y1 + yrs, m1 + mos)
    ty = TqY; tm = TqMo
    cd = d1
    if (cd > date_dim(ty, tm)) cd = date_dim(ty, tm)
    dys = date_days(y2, m2, d2) - date_days(ty, tm, cd)
    wks = 0
    if (largest == "week") {
        wks = date_trunc(dys / 7)
        dys = dys - wks * 7
    }
    return yrs " " mos " " wks " " dys
}

# ---- epoch / zone handling ----
# registers TqSec TqNs from (sec, ns) normalization
function temporal_epnorm(sec, ns,   q) {
    q = date_fdiv(ns, 1000000000)
    TqSec = sec + q; TqNs = DateR
}
# local date-time fields -> epoch "as if UTC": TqSec, TqNs
function temporal_localep(y, mo, d, h, mi, s, ml, mc, na) {
    TqSec = date_days(y, mo, d) * 86400 + h * 3600 + mi * 60 + s
    TqNs = ml * 1000000 + mc * 1000 + na
}
# epoch (sec, ns) shifted by offset ns, split into date/time registers
function temporal_dtfromep(sec, ns, offns,   q, offs, r, days) {
    q = date_fdiv(offns, 1000000000); offs = q; r = DateR
    sec += offs; ns += r
    if (ns >= 1000000000) { ns -= 1000000000; sec++ }
    days = date_fdiv(sec, 86400)
    r = DateR
    temporal_fromdays(days)
    TqH = int(r / 3600); r -= TqH * 3600
    TqMi = int(r / 60); TqS = r - TqMi * 60
    TqMl = int(ns / 1000000); ns -= TqMl * 1000000
    TqMc = int(ns / 1000); TqNa = ns - TqMc * 1000
}
function temporal_instwithin(sec, ns) {
    if (sec > 8640000000000 || sec < -8640000000000) return 0
    if (sec == 8640000000000 && ns != 0) return 0
    return 1
}
function temporal_isoffset(tz) {
    return substr(tz, 1, 1) == "+" || substr(tz, 1, 1) == "-"
}
# offset zone id "+hh:mm" -> ns
function temporal_offidns(tz,   sg) {
    sg = substr(tz, 1, 1) == "-" ? -1 : 1
    return sg * (substr(tz, 2, 2) * 60 + substr(tz, 5, 2)) * 60000000000
}
function temporal_tzhex(tz) { return hex(tz) }
# offset ns in effect at the instant
function temporal_tzoff(tz, sec, ns,   r) {
    if (temporal_isoffset(tz)) return temporal_offidns(tz)
    r = host_request("TZOFF\t" hex(tz) "\t" temporal_fmt(sec * 1000 + int(ns / 1000000)))
    if (host_error != "") { fail("RangeError", "time zone error: " host_error); return 0 }
    return r * 1000000
}
# possible instants for local (as-UTC) sec/ns in zone: sets TqPn (0,1,2), TqPs1 TqPn1, TqPs2 TqPn2
function temporal_possible(tz, lsec, lns,   r, a, i, o, u, chk, ms) {
    TqPn = 0
    if (temporal_isoffset(tz)) {
        o = temporal_offidns(tz)
        temporal_epnorm(lsec, lns - o)
        TqPn = 1; TqPs1 = TqSec; TqPn1 = TqNs
        return
    }
    ms = lsec * 1000 + int(lns / 1000000)
    r = host_request("TZLOCAL\t" hex(tz) "\t" temporal_fmt(ms))
    if (host_error != "") { fail("RangeError", "time zone error: " host_error); return }
    split(r, a, " ")
    for (i = 1; i <= 2; i++) {
        if (i == 2 && a[2] == a[1]) break
        o = a[i] * 1000000
        temporal_epnorm(lsec, lns - o)
        if (temporal_tzoff(tz, TqSec, TqNs) == o) {
            TqPn++
            if (TqPn == 1) { TqPs1 = TqSec; TqPn1 = TqNs }
            else { TqPs2 = TqSec; TqPn2 = TqNs }
        }
        if (EX) return
    }
}
# disambiguated instant for local time; result TqSec TqNs; returns 1 ok
function temporal_localtoinst(tz, y, mo, d, h, mi, s, ml, mc, na, disamb,   lsec, lns, ob, oa, gap, es, en, sec1, ns1) {
    temporal_localep(y, mo, d, h, mi, s, ml, mc, na)
    lsec = TqSec; lns = TqNs
    temporal_possible(tz, lsec, lns)
    if (EX) return 0
    if (TqPn == 1) { TqSec = TqPs1; TqNs = TqPn1; return temporal_instok() }
    if (TqPn == 2) {
        if (disamb == "reject") { fail("RangeError", "ambiguous local time"); return 0 }
        if (disamb == "later") { TqSec = TqPs2; TqNs = TqPn2 }
        else { TqSec = TqPs1; TqNs = TqPn1 }
        return temporal_instok()
    }
    if (disamb == "reject") { fail("RangeError", "local time does not exist"); return 0 }
    ob = temporal_tzoff(tz, lsec - 86400, lns)
    oa = temporal_tzoff(tz, lsec + 86400, lns)
    if (EX) return 0
    gap = oa - ob
    if (disamb == "earlier") {
        temporal_epnorm(lsec, lns - gap)
        temporal_possible(tz, TqSec, TqNs)
        if (EX) return 0
        if (TqPn == 0) { fail("RangeError", "invalid time zone transition"); return 0 }
        TqSec = TqPs1; TqNs = TqPn1
    } else {
        temporal_epnorm(lsec, lns + gap)
        temporal_possible(tz, TqSec, TqNs)
        if (EX) return 0
        if (TqPn == 0) { fail("RangeError", "invalid time zone transition"); return 0 }
        if (TqPn == 2) { TqSec = TqPs2; TqNs = TqPn2 } else { TqSec = TqPs1; TqNs = TqPn1 }
    }
    return temporal_instok()
}
function temporal_instok() {
    if (!temporal_instwithin(TqSec, TqNs)) { fail("RangeError", "instant out of range"); return 0 }
    return 1
}
# canonicalize a zone identifier; returns "" on failure (RangeError set)
function temporal_tzid(s,   i, c, parts, n, k, comp, r, h, m, sg, ok) {
    if (temporal_isoffset(s)) return temporal_offsetid(s)
    n = split(s, parts, "/")
    ok = 1
    for (k = 1; k <= n; k++) {
        comp = parts[k]
        if (comp == "" || comp == "." || comp == ".." || length(comp) > 255) ok = 0
        if (comp !~ /^[A-Za-z._][A-Za-z._0-9+-]*$/) ok = 0
    }
    if (!ok) { fail("RangeError", "invalid time zone identifier"); return "" }
    if (tolower(s) == "utc") return "UTC"
    r = host_request("TZCANON\t" hex(s))
    if (host_error != "") { fail("RangeError", "unknown time zone " s); return "" }
    return r
}
# "+hh", "+hh:mm", "+hhmm" -> "+hh:mm"
function temporal_offsetid(s,   h, m) {
    if (s ~ /^[+-][0-9][0-9]$/) { h = substr(s, 2, 2); m = "00" }
    else if (s ~ /^[+-][0-9][0-9]:[0-9][0-9]$/) { h = substr(s, 2, 2); m = substr(s, 5, 2) }
    else if (s ~ /^[+-][0-9][0-9][0-9][0-9]$/) { h = substr(s, 2, 2); m = substr(s, 4, 2) }
    else { fail("RangeError", "invalid UTC offset time zone"); return "" }
    if (h + 0 > 23 || m + 0 > 59) { fail("RangeError", "invalid UTC offset time zone"); return "" }
    return substr(s, 1, 1) h ":" m
}
function temporal_fmtoffset(ns, secs,   sg, h, m, s, fr, out) {
    sg = ns < 0 ? "-" : "+"
    if (ns < 0) ns = 0 - ns
    h = int(ns / 3600000000000); ns -= h * 3600000000000
    m = int(ns / 60000000000); ns -= m * 60000000000
    s = int(ns / 1000000000); fr = ns - s * 1000000000
    out = sg date_pad(h, 2) ":" date_pad(m, 2)
    if (secs && (s != 0 || fr != 0)) {
        out = out ":" date_pad(s, 2)
        if (fr != 0) { fr = sprintf("%09d", fr); sub(/0+$/, "", fr); out = out "." fr }
    }
    return out
}

# ---- ISO 8601 string parsing ----
# Parser state: TpSrc / TpPos; results in TpP[...]
function temporal_ch(   ) { return substr(TpSrc, TpPos, 1) }
function temporal_dg(n,   v) {
    v = date_digits(TpSrc, TpPos, n)
    if (v >= 0) TpPos += n
    return v
}
function temporal_bad(msg) {
    fail("RangeError", "invalid ISO string: " msg)
    return 0
}
function temporal_pclear() {
    TpP["date"] = 0; TpP["time"] = 0; TpP["z"] = 0; TpP["hasoff"] = 0; TpP["offns"] = 0
    TpP["offsub"] = 0; TpP["tz"] = ""; TpP["cal"] = ""; TpP["calcrit"] = 0; TpP["ncal"] = 0
    TpP["tzcrit"] = 0; TpP["Y"] = 0; TpP["Mo"] = 0; TpP["D"] = 0
    TpP["H"] = 0; TpP["Mi"] = 0; TpP["S"] = 0; TpP["Ml"] = 0; TpP["Mc"] = 0; TpP["Na"] = 0
}
# DateYear - MM - DD (separators optional but consistent); returns 1 on success without error
function temporal_pdate(   save, c, y, m, d, dash) {
    save = TpPos
    c = temporal_ch()
    if (c == "+" || c == "-") {
        TpPos++
        y = temporal_dg(6)
        if (y < 0) { TpPos = save; return 0 }
        if (c == "-") {
            if (y == 0) { TpPos = save; return 0 }
            y = 0 - y
        }
    } else {
        y = temporal_dg(4)
        if (y < 0) { TpPos = save; return 0 }
    }
    dash = (temporal_ch() == "-")
    if (dash) TpPos++
    m = temporal_dg(2)
    if (m < 0) { TpPos = save; return 0 }
    if (dash) {
        if (temporal_ch() != "-") { TpPos = save; return 0 }
        TpPos++
    }
    d = temporal_dg(2)
    if (d < 0) { TpPos = save; return 0 }
    TpP["date"] = 1; TpP["Y"] = y; TpP["Mo"] = m; TpP["D"] = d
    return 1
}
function temporal_pyearmonth(   save, c, y, m, dash) {
    save = TpPos
    c = temporal_ch()
    if (c == "+" || c == "-") {
        TpPos++
        y = temporal_dg(6)
        if (y < 0) { TpPos = save; return 0 }
        if (c == "-") {
            if (y == 0) { TpPos = save; return 0 }
            y = 0 - y
        }
    } else {
        y = temporal_dg(4)
        if (y < 0) { TpPos = save; return 0 }
    }
    if (temporal_ch() == "-") TpPos++
    m = temporal_dg(2)
    if (m < 0) { TpPos = save; return 0 }
    TpP["date"] = 1; TpP["Y"] = y; TpP["Mo"] = m; TpP["D"] = 1
    return 1
}
function temporal_pmonthday(   save, m, d, dash) {
    save = TpPos
    if (substr(TpSrc, TpPos, 2) == "--") TpPos += 2
    m = temporal_dg(2)
    if (m < 0) { TpPos = save; return 0 }
    dash = (temporal_ch() == "-")
    if (dash) TpPos++
    d = temporal_dg(2)
    if (d < 0) { TpPos = save; return 0 }
    TpP["date"] = 1; TpP["Y"] = 1972; TpP["Mo"] = m; TpP["D"] = d
    return 1
}
function temporal_pfrac(   save, c, q, f) {
    c = temporal_ch()
    if (c != "." && c != ",") return -1
    q = TpPos + 1
    while (q <= length(TpSrc) && index("0123456789", substr(TpSrc, q, 1)) > 0) q++
    if (q == TpPos + 1 || q - TpPos - 1 > 9) return -2
    f = substr(TpSrc, TpPos + 1, q - TpPos - 1)
    TpPos = q
    return substr(f "000000000", 1, 9) + 0
}
# time spec; fills TpP time fields. returns 1/0.
function temporal_ptime(   save, h, mi, s, fr, colon) {
    save = TpPos
    h = temporal_dg(2)
    if (h < 0) { TpPos = save; return 0 }
    mi = 0; s = 0; fr = 0
    colon = (temporal_ch() == ":")
    if (colon) {
        TpPos++
        mi = temporal_dg(2)
        if (mi < 0) { TpPos = save; return 0 }
        if (temporal_ch() == ":") {
            TpPos++
            s = temporal_dg(2)
            if (s < 0) { TpPos = save; return 0 }
            fr = temporal_pfrac()
            if (fr == -2) { TpPos = save; return 0 }
            if (fr < 0) fr = 0
        }
    } else {
        mi = temporal_dg(2)
        if (mi < 0) mi = 0
        else {
            s = temporal_dg(2)
            if (s < 0) s = 0
            else {
                fr = temporal_pfrac()
                if (fr == -2) { TpPos = save; return 0 }
                if (fr < 0) fr = 0
            }
        }
    }
    if (h > 23 || mi > 59 || s > 60) { TpPos = save; return 0 }
    if (s == 60) s = 59
    TpP["time"] = 1; TpP["H"] = h; TpP["Mi"] = mi; TpP["S"] = s
    TpP["Ml"] = int(fr / 1000000); TpP["Mc"] = int(fr / 1000) % 1000; TpP["Na"] = fr % 1000
    return 1
}
# UTC offset (numeric, with optional seconds/fraction) or Z
function temporal_poffset(   save, c, sg, h, mi, s, fr, colon) {
    save = TpPos
    c = temporal_ch()
    if (c == "Z" || c == "z") { TpPos++; TpP["z"] = 1; return 1 }
    if (c != "+" && c != "-") return 0
    sg = (c == "-") ? -1 : 1
    TpPos++
    h = temporal_dg(2)
    if (h < 0) { TpPos = save; return 0 }
    mi = 0; s = 0; fr = 0
    TpP["offsub"] = 0
    colon = (temporal_ch() == ":")
    if (colon) {
        TpPos++
        mi = temporal_dg(2)
        if (mi < 0) { TpPos = save; return 0 }
        if (temporal_ch() == ":") {
            TpPos++
            s = temporal_dg(2)
            if (s < 0) { TpPos = save; return 0 }
            TpP["offsub"] = 1
            fr = temporal_pfrac()
            if (fr == -2) { TpPos = save; return 0 }
            if (fr < 0) fr = 0
        }
    } else {
        mi = temporal_dg(2)
        if (mi < 0) mi = 0
        else {
            s = temporal_dg(2)
            if (s < 0) s = 0
            else {
                TpP["offsub"] = 1
                fr = temporal_pfrac()
                if (fr == -2) { TpPos = save; return 0 }
                if (fr < 0) fr = 0
            }
        }
    }
    if (h > 23 || mi > 59 || s > 59) { TpPos = save; return 0 }
    TpP["hasoff"] = 1
    TpP["offns"] = sg * (((h * 60 + mi) * 60 + s) * 1000000000 + fr)
    if (fr != 0) TpP["offsub"] = 1
    return 1
}
# annotations: [!][tz] then [!]key=value ...
function temporal_pann(   first, crit, q, body, key, val, eq, c) {
    first = 1
    while (temporal_ch() == "[") {
        q = index(substr(TpSrc, TpPos), "]")
        if (q == 0) return 0
        body = substr(TpSrc, TpPos + 1, q - 2)
        TpPos += q
        crit = 0
        if (substr(body, 1, 1) == "!") { crit = 1; body = substr(body, 2) }
        eq = index(body, "=")
        if (eq == 0) {
            if (!first || TpP["tz"] != "") return 0
            # Even when ignored, a zone annotation must match the grammar.
            # Do not require an IANA lookup unless a zone is actually used.
            if (temporal_isoffset(body)) {
                if (body !~ /^[+-]([01][0-9]|2[0-3])(:?[0-5][0-9])?$/) return 0
            } else if (body !~ /^[A-Za-z._][A-Za-z._0-9+-]*(\/[A-Za-z._][A-Za-z._0-9+-]*)*$/) return 0
            TpP["tz"] = body; TpP["tzcrit"] = crit
        } else {
            key = substr(body, 1, eq - 1); val = substr(body, eq + 1)
            if (key !~ /^[a-z_][a-z0-9_-]*$/) return 0
            if (val !~ /^[A-Za-z0-9]+(-[A-Za-z0-9]+)*$/) return 0
            if (key == "u-ca") {
                TpP["ncal"]++
                if (TpP["ncal"] == 1) { TpP["cal"] = val; TpP["calcrit"] = crit }
                else if (crit || TpP["calcrit"]) return 0
            } else if (crit) return 0
        }
        first = 0
    }
    return 1
}
# Date [T Time [Offset]] (full form)
function temporal_pfull(   c) {
    if (!temporal_pdate()) return 0
    c = temporal_ch()
    if (c == "T" || c == "t" || c == " ") {
        TpPos++
        if (!temporal_ptime()) return 0
        temporal_poffset()
    }
    return 1
}
function temporal_ptail() {
    if (!temporal_pann()) return 0
    return TpPos > length(TpSrc)
}
function temporal_ptry(form,   ok) {
    TpPos = 1
    temporal_pclear()
    if (form == "full") ok = temporal_pfull()
    else if (form == "ym") ok = temporal_pyearmonth()
    else if (form == "md") ok = temporal_pmonthday()
    else if (form == "time") {
        if (temporal_ch() == "T" || temporal_ch() == "t") { TpPos++; ok = temporal_ptime() }
        else ok = temporal_ptime()
        if (ok) temporal_poffset()
    }
    if (ok) ok = temporal_ptail()
    return ok
}
# kind: date datetime time instant zoned yearmonth monthday calendar tzstring
function temporal_isoparse(s, kind,   ok, ambig) {
    TpSrc = s
    ok = 0
    if (kind == "calendar") ok = temporal_ptry("time")
    if (!ok) ok = temporal_ptry("full")
    if (!ok && (kind == "yearmonth" || kind == "calendar")) ok = temporal_ptry("ym")
    if (!ok && (kind == "monthday" || kind == "calendar")) ok = temporal_ptry("md")
    if (!ok && kind == "time") {
        ambig = 0
        if (substr(s, 1, 1) != "T" && substr(s, 1, 1) != "t") {
            # only ambiguous when it is also a valid year-month or month-day
            if (temporal_ptry("ym") && temporal_validdate(TpP["Y"], TpP["Mo"], 1)) ambig = 1
            else if (temporal_ptry("md") && temporal_validdate(1972, TpP["Mo"], TpP["D"])) ambig = 1
        }
        if (ambig) return temporal_bad("ambiguous time string, requires T prefix: " s)
        ok = temporal_ptry("time")
    }
    if (!ok) return temporal_bad(s)
    # only date-bearing types interpret the calendar annotation
    if (kind != "time" && kind != "instant" && kind != "tzstring" && TpP["cal"] != "" && tolower(TpP["cal"]) != "iso8601")
        return temporal_bad("unsupported calendar " TpP["cal"])
    if (TpP["date"]) {
        if (!temporal_validdate(TpP["Y"], TpP["Mo"], TpP["D"])) return temporal_bad("date out of range")
    }
    if (kind == "time" && !TpP["time"]) return temporal_bad("no time")
    if ((kind == "instant" || kind == "zoned" || kind == "datetime" || kind == "date") && !TpP["date"]) return temporal_bad("no date")
    if (kind == "instant" && (!TpP["time"] || (!TpP["z"] && !TpP["hasoff"]))) return temporal_bad("instant requires offset")
    if (kind == "zoned" && TpP["tz"] == "") return temporal_bad("zoned date-time requires a time zone annotation")
    if (kind != "instant" && kind != "zoned" && kind != "tzstring" && TpP["z"] && !(kind == "relative" && TpP["tz"] != "")) return temporal_bad("UTC designator not allowed")
    return 1
}
# calendar identifier string (from strings or ISO strings with a calendar annotation); "" on error
function temporal_calid(s) {
    if (tolower(s) == "iso8601") return "iso8601"
    if (!temporal_isoparse(s, "calendar")) return ""
    return "iso8601"
}

# ---- Duration strings ----
# returns duration record or "" (RangeError set)
function temporal_pdur(s,   q, sg, p, n, c, nv, frac, unit, last, seen, intime, f, mult, vals, i, y, mo, w, d, h, mi, sec, ms, us, nsx, tdsec, tdns, hfr, mfr, sfr, nu, k) {
    s = toupper(s)
    n = length(s); p = 1
    sg = 1
    c = substr(s, p, 1)
    if (c == "+" || c == "-") { if (c == "-") sg = -1; p++ }
    if (substr(s, p, 1) != "P") return temporal_durbad(s)
    p++
    y = 0; mo = 0; w = 0; d = 0; h = 0; mi = 0; sec = 0; ms = 0; us = 0; nsx = 0
    last = 0; intime = 0; hfr = 0; mfr = 0; sfr = 0; seen = 0
    while (p <= n) {
        c = substr(s, p, 1)
        if (c == "T") {
            if (intime) return temporal_durbad(s)
            intime = 1; p++
            if (p > n) return temporal_durbad(s)
            continue
        }
        k = p
        while (k <= n && index("0123456789", substr(s, k, 1)) > 0) k++
        if (k == p) return temporal_durbad(s)
        nv = substr(s, p, k - p) + 0
        if (nv >= 9007199254740992) return temporal_durbad(s)
        frac = -1
        c = substr(s, k, 1)
        if (c == "." || c == ",") {
            q = k + 1
            while (q <= n && index("0123456789", substr(s, q, 1)) > 0) q++
            if (q == k + 1 || q - k - 1 > 9) return temporal_durbad(s)
            frac = substr(substr(s, k + 1, q - k - 1) "000000000", 1, 9) + 0
            k = q
            c = substr(s, k, 1)
        }
        if (last == 99) return temporal_durbad(s)
        if (!intime) {
            if (frac >= 0) return temporal_durbad(s)
            if (c == "Y" && last < 1) { y = nv; last = 1 }
            else if (c == "M" && last < 2) { mo = nv; last = 2 }
            else if (c == "W" && last < 3) { w = nv; last = 3 }
            else if (c == "D" && last < 4) { d = nv; last = 4 }
            else return temporal_durbad(s)
        } else {
            if (c == "H" && last < 5) { h = nv; last = 5; if (frac >= 0) { hfr = frac; last = 99 } }
            else if (c == "M" && last < 6) { mi = nv; last = 6; if (frac >= 0) { mfr = frac; last = 99 } }
            else if (c == "S" && last < 7) { sec = nv; last = 7; if (frac >= 0) { sfr = frac; last = 99 } }
            else return temporal_durbad(s)
        }
        seen = 1
        p = k + 1
    }
    if (!seen) return temporal_durbad(s)
    # fractional parts -> lower units
    if (hfr) {
        nu = hfr * 3600
        mi = mi + 0; temporal_tdfrom(0, 0, 0, 0, 0, nu)
        sec += TdS; nsx += TdN
    }
    if (mfr) {
        temporal_tdfrom(0, 0, 0, 0, 0, mfr * 60)
        sec += TdS; nsx += TdN
    }
    if (sfr) nsx += sfr
    if (hfr || mfr) {
        # carry whole minutes out of seconds produced from hour fraction
        if (hfr) { mi += int(sec / 60); sec = sec - int(sec / 60) * 60 }
    }
    ms = int(nsx / 1000000); us = int(nsx / 1000) % 1000; nsx = nsx % 1000
    return sg * y " " sg * mo " " sg * w " " sg * d " " sg * h " " sg * mi " " sg * sec " " sg * ms " " sg * us " " sg * nsx
}
function temporal_durbad(s) {
    fail("RangeError", "invalid duration string")
    return ""
}

# ---- object creation ----
function temporal_new(nt, cls,   p, o) {
    p = ordinary_proto(nt, "Temporal." cls ".prototype")
    if (EX) return U
    return obj(p, "Temporal." cls)
}
function temporal_mkdate(y, mo, d, nt,   o) {
    if (!temporal_validdate(y, mo, d) || !temporal_datewithin(y, mo, d)) return fail("RangeError", "invalid or out-of-range date")
    o = temporal_new(nt, "PlainDate")
    if (EX) return U
    TpY[o] = y; TpMo[o] = mo; TpD[o] = d
    return o
}
function temporal_mktime(h, mi, s, ml, mc, na, nt,   o) {
    if (h < 0 || h > 23 || mi < 0 || mi > 59 || s < 0 || s > 59 || ml < 0 || ml > 999 || mc < 0 || mc > 999 || na < 0 || na > 999) return fail("RangeError", "invalid time")
    o = temporal_new(nt, "PlainTime")
    if (EX) return U
    TpH[o] = h; TpMi[o] = mi; TpS[o] = s; TpMl[o] = ml; TpMc[o] = mc; TpNa[o] = na
    return o
}
function temporal_mkdt(y, mo, d, h, mi, s, ml, mc, na, nt,   o) {
    if (!temporal_validdate(y, mo, d) || h < 0 || h > 23 || mi < 0 || mi > 59 || s < 0 || s > 59 || ml < 0 || ml > 999 || mc < 0 || mc > 999 || na < 0 || na > 999) return fail("RangeError", "invalid date-time")
    if (!temporal_datetimewithin(y, mo, d, h, mi, s, ml, mc, na)) return fail("RangeError", "date-time out of range")
    o = temporal_new(nt, "PlainDateTime")
    if (EX) return U
    TpY[o] = y; TpMo[o] = mo; TpD[o] = d
    TpH[o] = h; TpMi[o] = mi; TpS[o] = s; TpMl[o] = ml; TpMc[o] = mc; TpNa[o] = na
    return o
}
function temporal_mkym(y, mo, d, nt,   o) {
    if (!temporal_validdate(y, mo, d)) return fail("RangeError", "invalid year-month")
    if (!temporal_ymwithin(y, mo)) return fail("RangeError", "year-month out of range")
    o = temporal_new(nt, "PlainYearMonth")
    if (EX) return U
    TpY[o] = y; TpMo[o] = mo; TpD[o] = d
    return o
}
function temporal_mkmd(mo, d, y, nt,   o) {
    if (!temporal_validdate(y, mo, d) || !temporal_datewithin(y, mo, d)) return fail("RangeError", "invalid month-day")
    o = temporal_new(nt, "PlainMonthDay")
    if (EX) return U
    TpY[o] = y; TpMo[o] = mo; TpD[o] = d
    return o
}
function temporal_mkinst(sec, ns, nt,   o) {
    if (!temporal_instwithin(sec, ns)) return fail("RangeError", "instant out of range")
    o = temporal_new(nt, "Instant")
    if (EX) return U
    TpSec[o] = sec; TpNs[o] = ns
    return o
}
function temporal_mkzdt(sec, ns, tz, nt,   o) {
    if (!temporal_instwithin(sec, ns)) return fail("RangeError", "instant out of range")
    o = temporal_new(nt, "ZonedDateTime")
    if (EX) return U
    TpSec[o] = sec; TpNs[o] = ns; TpTz[o] = tz
    return o
}
# duration record validation (IsValidDuration); returns 1 or throws RangeError
function temporal_takebits(v, factor,   max, prod) {
    if (v < 0) v = 0 - v
    if (v == 0) return 1
    max = int(TdB / factor)
    prod = max * factor
    while (prod >= TdB) { max--; prod -= factor }
    while (prod + factor < TdB) { max++; prod += factor }
    if (v > max) return 0
    TdB -= v * factor
    return 1
}
function temporal_durvalid(rec,   a, i, sg, v, frac, r, q, c) {
    split(rec, a, " ")
    sg = 0
    for (i = 1; i <= 10; i++) {
        v = a[i] + 0
        if (v < 0) { if (sg > 0) return 0; sg = -1 }
        else if (v > 0) { if (sg < 0) return 0; sg = 1 }
    }
    for (i = 1; i <= 3; i++) {
        v = a[i] + 0
        if (v >= 4294967296 || v <= -4294967296) return 0
    }
    TdB = 9007199254740992
    if (!temporal_takebits(a[4], 86400)) return 0
    if (!temporal_takebits(a[5], 3600)) return 0
    if (!temporal_takebits(a[6], 60)) return 0
    if (!temporal_takebits(a[7], 1)) return 0
    frac = 0
    v = a[8] + 0; if (v < 0) v = 0 - v
    r = v % 1000; q = (v - r) / 1000; frac += r * 1000000
    if (!temporal_takebits(q, 1)) return 0
    v = a[9] + 0; if (v < 0) v = 0 - v
    r = v % 1000000; q = (v - r) / 1000000; frac += r * 1000
    if (!temporal_takebits(q, 1)) return 0
    v = a[10] + 0; if (v < 0) v = 0 - v
    r = v % 1000000000; q = (v - r) / 1000000000; frac += r
    if (!temporal_takebits(q, 1)) return 0
    c = int(frac / 1000000000)
    if (c > 0 && !temporal_takebits(c, 1)) return 0
    return 1
}
function temporal_tdwithin(s, n) {
    if (s >= 9007199254740992 || s < -9007199254740992) return 0
    if (s == -9007199254740992 && n == 0) return 0
    return 1
}
function temporal_mkdur(rec, nt,   o, a, i) {
    if (!temporal_durvalid(rec)) return fail("RangeError", "invalid duration")
    o = temporal_new(nt, "Duration")
    if (EX) return U
    split(rec, a, " ")
    for (i = 1; i <= 10; i++) TpDur[o, i] = a[i] + 0
    return o
}
# Large subsecond fields may exceed AWK's integer-to-string fast path.
# Keep their binary64 integer values intact across record serialization.
function temporal_durformat(v) {
    return v >= 9007199254740992 || v <= -9007199254740992 ? temporal_fmt(v) : v
}
# Exact decimal digits -> nearest double, shifting the decimal point left by shift digits.
function temporal_decimal_shift(digits, shift, neg,   L, ip, fp, out) {
    sub(/^0+/, "", digits)
    if (digits == "") digits = "0"
    while (length(digits) <= shift) digits = "0" digits
    if (shift == 0) out = digits
    else {
        L = length(digits)
        ip = substr(digits, 1, L - shift)
        fp = substr(digits, L - shift + 1)
        out = ip "." fp
    }
    if (neg) out = "-" out
    return out + 0
}
# BigInt helpers (raw intern ids) for exact rational duration totals.
function temporal_bigadd2(a, b,   z) {
    BigTmp = 0; z = big_tmp()
    big_add(a, b, 1, z)
    return big_make(z)
}
function temporal_bigsub2(a, b,   z) {
    BigTmp = 0; z = big_tmp()
    big_add(a, b, -1, z)
    return big_make(z)
}
function temporal_bigmul2(a, b,   z) {
    BigTmp = 0; z = big_tmp()
    big_mul(a, b, z)
    return big_make(z)
}
function temporal_pair_magbig(s, n,   digs) {
    temporal_mag(s, n)
    digs = sprintf("%.0f", TdS) sprintf("%09.0f", TdN)
    return big_parse(digs)
}
function temporal_pair_diffmag(s1, n1, s2, n2) {
    temporal_tdsub(s1, n1, s2, n2)
    return temporal_pair_magbig(TdS, TdN)
}
function temporal_bigratio(nid, did,   pow1, prod, q, r, qstr) {
    pow1 = big_parse("10000000000000000000000000000000000000000")
    prod = temporal_bigmul2(nid, pow1)
    BigTmp = 0
    q = big_tmp(); r = big_tmp()
    big_divmag(prod, did, q, r)
    qstr = big_text(big_make(q))
    return temporal_decimal_shift(qstr, 40, 0)
}
function temporal_durfields(a,   i, r) {
    r = a[1]
    for (i = 2; i <= 10; i++) r = r " " temporal_durformat(a[i])
    return r
}
function temporal_durrec(o,   i, r) {
    r = TpDur[o, 1]
    for (i = 2; i <= 10; i++) r = r " " temporal_durformat(TpDur[o, i])
    return r
}
function temporal_dursign(rec,   a, i) {
    split(rec, a, " ")
    for (i = 1; i <= 10; i++) {
        if (a[i] + 0 < 0) return -1
        if (a[i] + 0 > 0) return 1
    }
    return 0
}
function temporal_durneg(rec,   a, i, r) {
    split(rec, a, " ")
    for (i = 1; i <= 10; i++) a[i] = 0 - a[i]
    return temporal_durfields(a)
}

# ---- property bags ----
function temporal_fields(item, list, F,   n, names, i, nm, v, p, x) {
    n = split(list, names, " ")
    for (i = 1; i <= n; i++) {
        nm = names[i]
        v = get(item, str(nm))
        if (EX) return 0
        if (v == U) continue
        if (nm == "day" || nm == "month") x = temporal_posint(v)
        else if (nm == "monthCode") {
            x = temporal_primstr(v)
            if (!EX && x !~ /^M[0-9][0-9]L?$/) fail("RangeError", "invalid month code")
            if (!EX && x ~ /^M00/) fail("RangeError", "invalid month code")
        }
        else if (nm == "offset") {
            x = temporal_primstr(v)
            if (!EX) temporal_offstr(x)
        }
        else if (nm == "timeZone") x = temporal_tzfromvalue(v)
        else x = temporal_int(v)
        if (EX) return 0
        F[nm] = x
    }
    return 1
}
# offset string -> TqOff (ns), TqOffSub (has seconds/fraction); returns 1 or RangeError
function temporal_offstr(s,   ok, save1, save2) {
    save1 = TpSrc; save2 = TpPos
    TpSrc = s; TpPos = 1
    TpP["z"] = 0; TpP["hasoff"] = 0
    ok = temporal_poffset()
    if (ok && (TpP["z"] || TpPos <= length(TpSrc))) ok = 0
    TqOff = TpP["offns"]; TqOffSub = TpP["offsub"]
    TpSrc = save1; TpPos = save2
    if (!ok) { fail("RangeError", "invalid UTC offset string"); return 0 }
    return 1
}
function temporal_tzfromvalue(v,   s) {
    if (temporal_istype(v, "ZonedDateTime")) return TpTz[v]
    if (T[v] != "string") { fail("TypeError", "time zone must be a string"); return "" }
    s = text(v)
    if (s ~ /^[A-Za-z._]/ || temporal_isoffset(s)) {
        if (s !~ /[0-9]+-[0-9]+/ || temporal_isoffset(s) || s ~ /\//) return temporal_tzid(s)
        if (s ~ /^[A-Za-z._][A-Za-z._0-9+-]*(\/[A-Za-z._][A-Za-z._0-9+-]*)*$/) return temporal_tzid(s)
    }
    if (!temporal_isoparse(s, "tzstring")) return ""
    if (TpP["tz"] != "") return temporal_tzid(TpP["tz"])
    if (TpP["z"]) return "UTC"
    if (TpP["hasoff"]) {
        if (TpP["offsub"]) { fail("RangeError", "offset time zone must have minute precision"); return "" }
        return temporal_fmtoffset(TpP["offns"], 0)
    }
    fail("RangeError", "string contains no time zone")
    return ""
}
# calendar identifier from the 'calendar' property of a bag / argument value; returns 1 on success
function temporal_calvalue(v,   s) {
    if (isobj(v) && substr(Kind[v], 1, 9) == "Temporal." && Kind[v] != "Temporal.Duration") return 1
    if (T[v] != "string") { fail("TypeError", "calendar must be a string"); return 0 }
    s = text(v)
    if (tolower(s) == "iso8601") return 1
    return temporal_calid(s) != ""
}
function temporal_calprop(item,   v) {
    v = get(item, str("calendar"))
    if (EX) return 0
    if (v == U) return 1
    return temporal_calvalue(v)
}
# month number from fields (month / monthCode); returns month or 0 with error set
function temporal_fmonth(F,   m, mc) {
    if ("monthCode" in F) {
        mc = F["monthCode"]
        if (length(mc) != 3 || mc > "M12") { fail("RangeError", "invalid month code"); return 0 }
        m = substr(mc, 2, 2) + 0
        if (("month" in F) && F["month"] != m) { fail("RangeError", "month and monthCode do not agree"); return 0 }
        return m
    }
    return F["month"]
}
# resolve date fields -> TqY TqMo TqD
function temporal_resdate(F, overflow,   m) {
    if (!("year" in F) || !("day" in F) || (!("month" in F) && !("monthCode" in F))) { fail("TypeError", "missing date fields"); return 0 }
    m = temporal_fmonth(F)
    if (EX) return 0
    if (!temporal_regdate(F["year"], m, F["day"], overflow)) return 0
    if (!temporal_datewithin(TqY, TqMo, TqD)) { fail("RangeError", "date out of range"); return 0 }
    return 1
}
function temporal_restime(F, overflow) {
    return temporal_regtime(("hour" in F) ? F["hour"] : 0, ("minute" in F) ? F["minute"] : 0, ("second" in F) ? F["second"] : 0, ("millisecond" in F) ? F["millisecond"] : 0, ("microsecond" in F) ? F["microsecond"] : 0, ("nanosecond" in F) ? F["nanosecond"] : 0, overflow)
}

# ---- getting dates/times out of values ----
# zone offset instants: ZonedDateTime fields -> registers
function temporal_zdtfields(o) {
    temporal_dtfromep(TpSec[o], TpNs[o], temporal_tzoff(TpTz[o], TpSec[o], TpNs[o]))
}

# ---- ToTemporal* ----
function temporal_todate(item, options,   opts, ov, F, c, o, s, y, m, d) {
    if (isobj(item)) {
        if (temporal_istype(item, "PlainDate")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdate(TpY[item], TpMo[item], TpD[item], 0)
        }
        if (temporal_istype(item, "ZonedDateTime")) {
            temporal_zdtfields(item); if (EX) return U
            y = TqY; m = TqMo; d = TqD
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdate(y, m, d, 0)
        }
        if (temporal_istype(item, "PlainDateTime")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdate(TpY[item], TpMo[item], TpD[item], 0)
        }
        temporal_calprop(item); if (EX) return U
        temporal_fields(item, "day month monthCode year", F); if (EX) return U
        opts = temporal_optobj(options); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!temporal_resdate(F, ov)) return U
        return temporal_mkdate(TqY, TqMo, TqD, 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to PlainDate")
    if (!temporal_isoparse(text(item), "date")) return U
    y = TpP["Y"]; m = TpP["Mo"]; d = TpP["D"]
    opts = temporal_optobj(options); if (EX) return U
    temporal_overflow(opts); if (EX) return U
    return temporal_mkdate(y, m, d, 0)
}
function temporal_totime(item, options,   opts, ov, F, h, mi, s, ml, mc, na) {
    if (isobj(item)) {
        if (temporal_istype(item, "PlainTime") || temporal_istype(item, "PlainDateTime")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mktime(TpH[item], TpMi[item], TpS[item], TpMl[item], TpMc[item], TpNa[item], 0)
        }
        if (temporal_istype(item, "ZonedDateTime")) {
            temporal_zdtfields(item); if (EX) return U
            h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mktime(h, mi, s, ml, mc, na, 0)
        }
        temporal_fields(item, "hour microsecond millisecond minute nanosecond second", F); if (EX) return U
        if (!("hour" in F) && !("minute" in F) && !("second" in F) && !("millisecond" in F) && !("microsecond" in F) && !("nanosecond" in F)) return fail("TypeError", "no time fields")
        opts = temporal_optobj(options); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!temporal_restime(F, ov)) return U
        return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to PlainTime")
    if (!temporal_isoparse(text(item), "time")) return U
    h = TpP["H"]; mi = TpP["Mi"]; s = TpP["S"]; ml = TpP["Ml"]; mc = TpP["Mc"]; na = TpP["Na"]
    opts = temporal_optobj(options); if (EX) return U
    temporal_overflow(opts); if (EX) return U
    return temporal_mktime(h, mi, s, ml, mc, na, 0)
}
function temporal_todt(item, options,   opts, ov, F, h, mi, s, ml, mc, na, y, m, d) {
    if (isobj(item)) {
        if (temporal_istype(item, "PlainDateTime")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdt(TpY[item], TpMo[item], TpD[item], TpH[item], TpMi[item], TpS[item], TpMl[item], TpMc[item], TpNa[item], 0)
        }
        if (temporal_istype(item, "ZonedDateTime")) {
            temporal_zdtfields(item); if (EX) return U
            y = TqY; m = TqMo; d = TqD; h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdt(y, m, d, h, mi, s, ml, mc, na, 0)
        }
        if (temporal_istype(item, "PlainDate")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkdt(TpY[item], TpMo[item], TpD[item], 0, 0, 0, 0, 0, 0, 0)
        }
        temporal_calprop(item); if (EX) return U
        temporal_fields(item, "day hour microsecond millisecond minute month monthCode nanosecond second year", F); if (EX) return U
        opts = temporal_optobj(options); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!temporal_resdate(F, ov)) return U
        y = TqY; m = TqMo; d = TqD
        if (!temporal_restime(F, ov)) return U
        return temporal_mkdt(y, m, d, TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to PlainDateTime")
    if (!temporal_isoparse(text(item), "datetime")) return U
    y = TpP["Y"]; m = TpP["Mo"]; d = TpP["D"]
    h = TpP["H"]; mi = TpP["Mi"]; s = TpP["S"]; ml = TpP["Ml"]; mc = TpP["Mc"]; na = TpP["Na"]
    opts = temporal_optobj(options); if (EX) return U
    temporal_overflow(opts); if (EX) return U
    return temporal_mkdt(y, m, d, h, mi, s, ml, mc, na, 0)
}
function temporal_toym(item, options,   opts, ov, F, y, m) {
    if (isobj(item)) {
        if (temporal_istype(item, "PlainYearMonth")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkym(TpY[item], TpMo[item], TpD[item], 0)
        }
        temporal_calprop(item); if (EX) return U
        temporal_fields(item, "month monthCode year", F); if (EX) return U
        opts = temporal_optobj(options); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!("year" in F) || (!("month" in F) && !("monthCode" in F))) return fail("TypeError", "missing year-month fields")
        m = temporal_fmonth(F); if (EX) return U
        if (!temporal_regdate(F["year"], m, 1, ov)) return U
        return temporal_mkym(TqY, TqMo, 1, 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to PlainYearMonth")
    if (!temporal_isoparse(text(item), "yearmonth")) return U
    y = TpP["Y"]; m = TpP["Mo"]
    opts = temporal_optobj(options); if (EX) return U
    temporal_overflow(opts); if (EX) return U
    return temporal_mkym(y, m, 1, 0)
}
function temporal_tomd(item, options,   opts, ov, F, y, m, d, mc, ry) {
    if (isobj(item)) {
        if (temporal_istype(item, "PlainMonthDay")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkmd(TpMo[item], TpD[item], TpY[item], 0)
        }
        temporal_calprop(item); if (EX) return U
        temporal_fields(item, "day month monthCode year", F); if (EX) return U
        opts = temporal_optobj(options); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!("day" in F) || (!("month" in F) && !("monthCode" in F))) return fail("TypeError", "missing month-day fields")
        m = temporal_fmonth(F); if (EX) return U
        ry = ("year" in F) ? F["year"] : 1972
        if (!temporal_regdate(ry, m, F["day"], ov)) return U
        return temporal_mkmd(TqMo, TqD, 1972, 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to PlainMonthDay")
    if (!temporal_isoparse(text(item), "monthday")) return U
    m = TpP["Mo"]; d = TpP["D"]
    opts = temporal_optobj(options); if (EX) return U
    temporal_overflow(opts); if (EX) return U
    return temporal_mkmd(m, d, 1972, 0)
}
# instant from parsed fields with offset: sets TqSec TqNs
function temporal_parsedinstant(   off) {
    off = TpP["z"] ? 0 : TpP["offns"]
    temporal_localep(TpP["Y"], TpP["Mo"], TpP["D"], TpP["H"], TpP["Mi"], TpP["S"], TpP["Ml"], TpP["Mc"], TpP["Na"])
    temporal_epnorm(TqSec, TqNs - off)
}
function temporal_toinstant(item,   p, o) {
    if (isobj(item)) {
        if (temporal_istype(item, "Instant") || temporal_istype(item, "ZonedDateTime")) return temporal_mkinst(TpSec[item], TpNs[item], 0)
    }
    p = primitive(item, "string")
    if (EX) return U
    if (T[p] != "string") return fail("TypeError", "cannot convert value to Instant")
    if (!temporal_isoparse(text(p), "instant")) return U
    temporal_parsedinstant()
    return temporal_mkinst(TqSec, TqNs, 0)
}
function temporal_disamb(opts,   v, s) {
    v = temporal_opt(opts, "disambiguation")
    if (EX || v == U) return "compatible"
    s = text(tostr(v))
    if (EX) return ""
    if (s != "compatible" && s != "earlier" && s != "later" && s != "reject") { fail("RangeError", "invalid disambiguation"); return "" }
    return s
}
function temporal_offopt(opts, dflt,   v, s) {
    v = temporal_opt(opts, "offset")
    if (EX || v == U) return dflt
    s = text(tostr(v))
    if (EX) return ""
    if (s != "use" && s != "prefer" && s != "ignore" && s != "reject") { fail("RangeError", "invalid offset option"); return "" }
    return s
}
# InterpretISODateTimeOffset -> TqSec TqNs.  behaviour: wall | exact | option; startofday flag
function temporal_interp(y, mo, d, h, mi, s, ml, mc, na, behaviour, offns, tz, disamb, offopt, matchmin, startofday,   i, o, c, lsec, lns, cand, co) {
    if (startofday) return temporal_startofday(tz, y, mo, d)
    if (!temporal_datetimewithin(y, mo, d, h, mi, s, ml, mc, na)) { fail("RangeError", "date-time out of range"); return 0 }
    if (behaviour == "wall" || offopt == "ignore")
        return temporal_localtoinst(tz, y, mo, d, h, mi, s, ml, mc, na, disamb)
    temporal_localep(y, mo, d, h, mi, s, ml, mc, na)
    lsec = TqSec; lns = TqNs
    if (behaviour == "exact" || offopt == "use") {
        temporal_epnorm(lsec, lns - offns)
        return temporal_instok()
    }
    # prefer/reject need the wall-clock time itself to be within [min instant, max instant + 1 day)
    if (lsec < -8640000000000 || lsec >= 8640000000000 + 86400) { fail("RangeError", "wall-clock time out of range"); return 0 }
    temporal_possible(tz, lsec, lns)
    if (EX) return 0
    for (i = 1; i <= TqPn; i++) {
        cand = (i == 1) ? TqPs1 : TqPs2
        c = (i == 1) ? TqPn1 : TqPn2
        co = temporal_tzoff(tz, cand, c)
        if (matchmin) { if (temporal_roundns(co + 86400000000000, 60000000000, "halfExpand") == temporal_roundns(offns + 86400000000000, 60000000000, "halfExpand")) { TqSec = cand; TqNs = c; return temporal_instok() } }
        else if (co == offns) { TqSec = cand; TqNs = c; return temporal_instok() }
    }
    if (offopt == "reject") { fail("RangeError", "offset does not match time zone"); return 0 }
    return temporal_localtoinst(tz, y, mo, d, h, mi, s, ml, mc, na, disamb)
}
function temporal_startofday(tz, y, mo, d,   lsec, lns, ob, oa) {
    temporal_localep(y, mo, d, 0, 0, 0, 0, 0, 0)
    lsec = TqSec; lns = 0
    temporal_possible(tz, lsec, lns)
    if (EX) return 0
    if (TqPn >= 1) { TqSec = TqPs1; TqNs = TqPn1; return temporal_instok() }
    ob = temporal_tzoff(tz, lsec - 86400, 0)
    if (EX) return 0
    temporal_epnorm(lsec, 0 - ob)
    return temporal_instok()
}
function temporal_tozdt(item, options,   opts, F, dis, offo, ov, tz, y, m, d, h, mi, s, ml, mc, na, behaviour, offns, matchmin, sod, p) {
    if (isobj(item)) {
        if (temporal_istype(item, "ZonedDateTime")) {
            opts = temporal_optobj(options); if (EX) return U
            temporal_disamb(opts); if (EX) return U
            temporal_offopt(opts, "reject"); if (EX) return U
            temporal_overflow(opts); if (EX) return U
            return temporal_mkzdt(TpSec[item], TpNs[item], TpTz[item], 0)
        }
        temporal_calprop(item); if (EX) return U
        temporal_fields(item, "day hour microsecond millisecond minute month monthCode nanosecond offset second timeZone year", F); if (EX) return U
        if (!("timeZone" in F)) return fail("TypeError", "timeZone is required")
        tz = F["timeZone"]
        opts = temporal_optobj(options); if (EX) return U
        dis = temporal_disamb(opts); if (EX) return U
        offo = temporal_offopt(opts, "reject"); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!temporal_resdate(F, ov)) return U
        y = TqY; m = TqMo; d = TqD
        if (!temporal_restime(F, ov)) return U
        h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
        behaviour = "wall"; offns = 0
        if ("offset" in F) { behaviour = "option"; temporal_offstr(F["offset"]); offns = TqOff }
        matchmin = 0
    } else {
        if (T[item] != "string") return fail("TypeError", "cannot convert value to ZonedDateTime")
        if (!temporal_isoparse(text(item), "zoned")) return U
        p = TpP["tz"]
        tz = temporal_tzid(p); if (EX) return U
        y = TpP["Y"]; m = TpP["Mo"]; d = TpP["D"]
        h = TpP["H"]; mi = TpP["Mi"]; s = TpP["S"]; ml = TpP["Ml"]; mc = TpP["Mc"]; na = TpP["Na"]
        sod = !TpP["time"]
        behaviour = "wall"; offns = 0
        if (TpP["z"]) behaviour = "exact"
        else if (TpP["hasoff"]) { behaviour = "option"; offns = TpP["offns"] }
        matchmin = (behaviour == "option" && !TpP["offsub"])
        opts = temporal_optobj(options); if (EX) return U
        dis = temporal_disamb(opts); if (EX) return U
        offo = temporal_offopt(opts, "reject"); if (EX) return U
        temporal_overflow(opts); if (EX) return U
        if (behaviour == "exact") offo = "reject"
    }
    if (!temporal_interp(y, m, d, h, mi, s, ml, mc, na, behaviour, offns, tz, dis, offo, matchmin, sod)) return U
    return temporal_mkzdt(TqSec, TqNs, tz, 0)
}
function temporal_todur(item,   F, i, v, a, any, rec, p) {
    if (isobj(item)) {
        if (temporal_istype(item, "Duration")) return temporal_mkdur(temporal_durrec(item), 0)
        any = 0
        for (i = 1; i <= 10; i++) a[i] = 0
        # alphabetical order of property names
        split("4 5 9 8 6 2 10 7 3 1", F, " ")
        for (i = 1; i <= 10; i++) {
            v = get(item, str(TpDurName[F[i]]))
            if (EX) return U
            if (v == U) continue
            a[F[i]] = temporal_intif(v)
            if (EX) return U
            any = 1
        }
        if (!any) return fail("TypeError", "duration-like object has no duration properties")
        return temporal_mkdur(temporal_durfields(a), 0)
    }
    if (T[item] != "string") return fail("TypeError", "cannot convert value to Duration")
    rec = temporal_pdur(text(item))
    if (EX || rec == "") return U
    return temporal_mkdur(rec, 0)
}

# ---- formatting ----
function temporal_fmtyear(y) {
    if (y >= 0 && y <= 9999) return date_pad(y, 4)
    if (y < 0) return "-" date_pad(0 - y, 6)
    return "+" date_pad(y, 6)
}
function temporal_fmtdate(y, m, d) {
    return temporal_fmtyear(y) "-" date_pad(m, 2) "-" date_pad(d, 2)
}
# precision: "auto", "minute" or digits 0..9
function temporal_fmttime(h, mi, s, ml, mc, na, precision,   fr, out) {
    out = date_pad(h, 2) ":" date_pad(mi, 2)
    if (precision == "minute") return out
    out = out ":" date_pad(s, 2)
    fr = sprintf("%03d%03d%03d", ml, mc, na)
    if (precision == "auto") {
        sub(/0+$/, "", fr)
        if (fr != "") out = out "." fr
    } else if (precision > 0) out = out "." substr(fr, 1, precision)
    return out
}
function temporal_calshow(opts,   v, s) {
    v = temporal_opt(opts, "calendarName")
    if (EX || v == U) return "auto"
    s = text(tostr(v))
    if (EX) return ""
    if (s != "auto" && s != "always" && s != "never" && s != "critical") { fail("RangeError", "invalid calendarName"); return "" }
    return s
}
function temporal_calann(show) {
    if (show == "always") return "[u-ca=iso8601]"
    if (show == "critical") return "[!u-ca=iso8601]"
    return ""
}
# fractionalSecondDigits option: "auto" or 0..9
function temporal_fsd(opts,   v, p, x) {
    v = temporal_opt(opts, "fractionalSecondDigits")
    if (EX || v == U) return "auto"
    if (T[v] != "number") {
        p = text(tostr(v))
        if (EX) return ""
        if (p != "auto") { fail("RangeError", "invalid fractionalSecondDigits"); return "" }
        return "auto"
    }
    if (v == NAN || v == PINF || v == NINF) { fail("RangeError", "invalid fractionalSecondDigits"); return "" }
    x = date_floor(N[v])
    if (x < 0 || x > 9) { fail("RangeError", "invalid fractionalSecondDigits"); return "" }
    return x
}
# toString rounding settings: sets TqPrec ("auto"/"minute"/0..9), TqPUnit, TqPInc, TqPMode, TqShowOff, TqShowTz, TqTzOpt.
# kind: "" | "instant" (timeZone option) | "zoned" (offset and timeZoneName options). returns 1 / 0
function temporal_tsopts(opts, kind,   digits, mode, su, v, s) {
    TqShowOff = "auto"; TqShowTz = "auto"; TqTzOpt = U
    digits = temporal_fsd(opts); if (EX) return 0
    if (kind == "zoned") {
        v = temporal_opt(opts, "offset"); if (EX) return 0
        if (v != U) {
            s = text(tostr(v)); if (EX) return 0
            if (s != "auto" && s != "never") { fail("RangeError", "invalid offset option"); return 0 }
            TqShowOff = s
        }
    }
    mode = temporal_roundmode(opts, "trunc"); if (EX) return 0
    su = temporal_unitopt(opts, "smallestUnit", ""); if (EX) return 0
    if (kind == "instant") { TqTzOpt = temporal_opt(opts, "timeZone"); if (EX) return 0 }
    if (kind == "zoned") {
        v = temporal_opt(opts, "timeZoneName"); if (EX) return 0
        if (v != U) {
            s = text(tostr(v)); if (EX) return 0
            if (s != "auto" && s != "never" && s != "critical") { fail("RangeError", "invalid timeZoneName option"); return 0 }
            TqShowTz = s
        }
    }
    if (!temporal_unitcheck(su, "time", 0)) return 0
    if (su == "hour") { fail("RangeError", "smallestUnit hour is not allowed"); return 0 }
    TqPMode = mode
    if (su == "minute") { TqPrec = "minute"; TqPUnit = "minute"; TqPInc = 1; return 1 }
    if (su == "second") { TqPrec = 0; TqPUnit = "second"; TqPInc = 1; return 1 }
    if (su == "millisecond") { TqPrec = 3; TqPUnit = "millisecond"; TqPInc = 1; return 1 }
    if (su == "microsecond") { TqPrec = 6; TqPUnit = "microsecond"; TqPInc = 1; return 1 }
    if (su == "nanosecond") { TqPrec = 9; TqPUnit = "nanosecond"; TqPInc = 1; return 1 }
    if (digits == "auto") { TqPrec = "auto"; TqPUnit = "nanosecond"; TqPInc = 1; return 1 }
    TqPrec = digits
    if (digits == 0) { TqPUnit = "second"; TqPInc = 1 }
    else if (digits <= 3) { TqPUnit = "millisecond"; TqPInc = 10 ^ (3 - digits) }
    else if (digits <= 6) { TqPUnit = "microsecond"; TqPInc = 10 ^ (6 - digits) }
    else { TqPUnit = "nanosecond"; TqPInc = 10 ^ (9 - digits) }
    TqPInc = int(TqPInc + 0.5)
    return 1
}
# round a time-of-day (ns) by TqP* settings; result tod, with day carry in TqCarry
function temporal_roundtod(tod, unit, inc, mode,   m, r) {
    if (unit == "day") m = 86400000000000 * inc
    else if (unit == "hour") m = 3600000000000 * inc
    else if (unit == "minute") m = 60000000000 * inc
    else if (unit == "second") m = 1000000000 * inc
    else m = TpUnitNs[unit] * inc
    r = temporal_roundns(tod, m, mode)
    TqCarry = 0
    if (r >= 86400000000000) { r -= 86400000000000; TqCarry = 1 }
    return r
}
function temporal_instring(sec, ns, tz, prec,   off, o) {
    if (tz == "") {
        temporal_dtfromep(sec, ns, 0)
        return temporal_fmtdate(TqY, TqMo, TqD) "T" temporal_fmttime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, prec) "Z"
    }
    off = temporal_tzoff(tz, sec, ns)
    if (EX) return ""
    temporal_dtfromep(sec, ns, off)
    return temporal_fmtdate(TqY, TqMo, TqD) "T" temporal_fmttime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, prec) temporal_fmtoffset(temporal_roundns(off + 86400000000000, 60000000000, "halfExpand") - 86400000000000, 0)
}
# Duration string
function temporal_durstring(rec, prec,   a, i, out, sg, fr, tp, ss, frs, zero) {
    split(rec, a, " ")
    sg = temporal_dursign(rec)
    zero = (sg == 0)
    for (i = 1; i <= 10; i++) a[i] = (a[i] < 0 ? 0 - a[i] : a[i]) + 0
    out = (sg < 0 ? "-" : "") "P"
    if (a[1]) out = out temporal_fmt(a[1]) "Y"
    if (a[2]) out = out temporal_fmt(a[2]) "M"
    if (a[3]) out = out temporal_fmt(a[3]) "W"
    if (a[4]) out = out temporal_fmt(a[4]) "D"
    temporal_tdfrom(0, 0, a[7], a[8], a[9], a[10])
    ss = TdS; frs = TdN
    tp = ""
    if (a[5]) tp = tp temporal_fmt(a[5]) "H"
    if (a[6]) tp = tp temporal_fmt(a[6]) "M"
    if (ss || frs || zero || prec != "auto") {
        fr = sprintf("%09d", frs)
        if (prec == "auto") { sub(/0+$/, "", fr); tp = tp temporal_fmt(ss) (fr != "" ? "." fr : "") "S" }
        else if (prec == 0) tp = tp temporal_fmt(ss) "S"
        else tp = tp temporal_fmt(ss) "." substr(fr, 1, prec) "S"
    }
    if (tp != "") out = out "T" tp
    return out
}

# ---- duration engine ----
# internal duration record: "y mo w d s n" (date fields, then time duration seconds / ns)
function temporal_tdsub(s1, n1, s2, n2) { temporal_tdnorm(s1 - s2, n1 - n2) }
function temporal_cmp2(a, b) {
    # sign of a*1e9 + b where -1e9 < b < 2e9
    if (a >= 1) return 1
    if (a == 0) return b > 0 ? 1 : (b < 0 ? -1 : 0)
    if (a == -1) return b > 1000000000 ? 1 : (b == 1000000000 ? 0 : -1)
    return -1
}
function temporal_roundmag(q, cmp, hasrem, neg, mode) {
    if (!hasrem) return q
    if (mode == "ceil") return neg ? q : q + 1
    if (mode == "floor") return neg ? q + 1 : q
    if (mode == "trunc") return q
    if (mode == "expand") return q + 1
    if (cmp > 0) return q + 1
    if (cmp < 0) return q
    if (mode == "halfCeil") return neg ? q : q + 1
    if (mode == "halfFloor") return neg ? q + 1 : q
    if (mode == "halfTrunc") return q
    if (mode == "halfExpand") return q + 1
    return (q - 2 * date_floor(q / 2) == 0) ? q : q + 1
}
# time duration -> duration record for given largest unit (time part only, plus days when largest is day)
function temporal_tdtodur(s, n, largest,   sg, S, N, d, h, mi, sec, ml, mc, na, r) {
    sg = temporal_tdsign(s, n)
    temporal_mag(s, n)
    S = TdS; N = TdN
    d = 0; h = 0; mi = 0
    if (largest == "day") { d = int(S / 86400); S -= d * 86400 }
    if (largest == "day" || largest == "hour") { h = int(S / 3600); S -= h * 3600 }
    if (largest == "day" || largest == "hour" || largest == "minute") { mi = int(S / 60); S -= mi * 60 }
    sec = S; ml = int(N / 1000000); mc = int(N / 1000) % 1000; na = N % 1000
    if (largest == "millisecond") { ml = (sprintf("%.0f", S) sprintf("%03.0f", int(N / 1000000))) + 0; sec = 0 }
    else if (largest == "microsecond") { mc = (sprintf("%.0f", S) sprintf("%06.0f", int(N / 1000))) + 0; sec = 0; ml = 0 }
    else if (largest == "nanosecond") { na = (sprintf("%.0f", S) sprintf("%09.0f", N)) + 0; sec = 0; ml = 0; mc = 0 }
    r = "0 0 0 " (sg * d) " " (sg * h) " " (sg * mi) " " (sg * sec) " " temporal_durformat(sg * ml) " " temporal_durformat(sg * mc) " " temporal_durformat(sg * na)
    return r
}
# internal -> duration record
function temporal_idur2dur(idur, largest,   a, t, b, i, r, lu) {
    split(idur, a, " ")
    lu = TpRank[largest] >= 6 ? (largest == "day" ? "day" : "hour") : largest
    t = temporal_tdtodur(a[5], a[6], lu)
    split(t, b, " ")
    return (a[1] + 0) " " (a[2] + 0) " " (a[3] + 0) " " (a[4] + b[4]) " " (b[5] + 0) " " (b[6] + 0) " " (b[7] + 0) " " (b[8] + 0) " " (b[9] + 0) " " (b[10] + 0)
}
# duration record -> internal (days remain separate)
function temporal_dur2idur(rec,   a) {
    split(rec, a, " ")
    temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
    return (a[1] + 0) " " (a[2] + 0) " " (a[3] + 0) " " (a[4] + 0) " " TdS " " TdN
}
function temporal_idursign(idur,   a, i) {
    split(idur, a, " ")
    for (i = 1; i <= 4; i++) {
        if (a[i] + 0 < 0) return -1
        if (a[i] + 0 > 0) return 1
    }
    return temporal_tdsign(a[5] + 0, a[6] + 0)
}
function temporal_defaultlargest(rec,   a, i) {
    split(rec, a, " ")
    for (i = 1; i <= 10; i++) if (a[i] + 0 != 0) return TpRankName[10 - i]
    return "nanosecond"
}
function temporal_isdateunit(u) { return TpRank[u] >= 6 }
function temporal_iscalunit(u) { return TpRank[u] >= 7 }
# date part helpers: add y/mo/w/d to origin date -> TqY TqMo TqD (constrain)
function temporal_origin(y, mo, d, h, mi, s, ml, mc, na, tz) {
    TpOy = y; TpOmo = mo; TpOd = d; TpOh = h; TpOmi = mi; TpOs = s; TpOml = ml; TpOmc = mc; TpOna = na; TpOtz = tz
}
# epoch of (date regs from TqY..) combined with origin time; -> TqSec TqNs
function temporal_originep(y, mo, d) {
    if (TpOtz == "") {
        temporal_localep(y, mo, d, TpOh, TpOmi, TpOs, TpOml, TpOmc, TpOna)
        return 1
    }
    return temporal_localtoinst(TpOtz, y, mo, d, TpOh, TpOmi, TpOs, TpOml, TpOmc, TpOna, "compatible")
}
# result in TnIdur TnSec TnNs TnExp TnTotal
function temporal_nudgecal(idur, dsec, dns, inc, unit, mode,   a, sign, y, mo, w, d, r1, r2, sy, sm, sw, sd, ey, em, ew, ed, ssec, sns, esec, ens, ds, dn, es, en, q, c, hasrem, res, wy, wm, wd, wk, wka, ud, A, B, neg, shift, okwin, absr, numid, denid, totid, totv) {
    split(idur, a, " ")
    sign = temporal_idursign(idur)
    y = a[1] + 0; mo = a[2] + 0; w = a[3] + 0; d = a[4] + 0
    if (unit == "week") {
        if (!temporal_adddate(TpOy, TpOmo, TpOd, y, mo, 0, 0, "constrain")) return 0
        wy = TqY; wm = TqMo; wd = TqD
        temporal_fromdays(date_days(wy, wm, wd) + d)
        ud = temporal_diffdate(wy, wm, wd, TqY, TqMo, TqD, "week")
        split(ud, wka, " ")
        wk = w + wka[3]
    }
    for (shift = 0; shift <= 1; shift++) {
        if (unit == "year") {
            r1 = sign * date_floor((y < 0 ? 0 - y : y) / inc) * inc
            if (shift) r1 += inc * sign
            r2 = r1 + inc * sign; sy = r1; sm = 0; sw = 0; sd = 0; ey = r2; em = 0; ew = 0; ed = 0
        } else if (unit == "month") {
            r1 = sign * date_floor((mo < 0 ? 0 - mo : mo) / inc) * inc
            if (shift) r1 += inc * sign
            r2 = r1 + inc * sign; sy = y; sm = r1; sw = 0; sd = 0; ey = y; em = r2; ew = 0; ed = 0
        } else if (unit == "week") {
            r1 = sign * date_floor((wk < 0 ? 0 - wk : wk) / inc) * inc
            if (shift) r1 += inc * sign
            r2 = r1 + inc * sign; sy = y; sm = mo; sw = r1; sd = 0; ey = y; em = mo; ew = r2; ed = 0
        } else {
            r1 = sign * date_floor((d < 0 ? 0 - d : d) / inc) * inc
            if (shift) r1 += inc * sign
            r2 = r1 + inc * sign; sy = y; sm = mo; sw = w; sd = r1; ey = y; em = mo; ew = w; ed = r2
        }
        if (!temporal_adddate(TpOy, TpOmo, TpOd, sy, sm, sw, sd, "constrain")) return 0
        if (!temporal_originep(TqY, TqMo, TqD)) return 0
        ssec = TqSec; sns = TqNs
        if (!temporal_adddate(TpOy, TpOmo, TpOd, ey, em, ew, ed, "constrain")) return 0
        if (!temporal_originep(TqY, TqMo, TqD)) return 0
        esec = TqSec; ens = TqNs
        if (shift == 0) {
            if (sign > 0) okwin = (temporal_tdcmp(dsec, dns, ssec, sns) >= 0 && temporal_tdcmp(dsec, dns, esec, ens) <= 0)
            else okwin = (temporal_tdcmp(dsec, dns, esec, ens) >= 0 && temporal_tdcmp(dsec, dns, ssec, sns) <= 0)
            if (!okwin) continue
        }
        break
    }
    temporal_tdmulsign(dsec, dns, ssec, sns, sign); ds = TdS; dn = TdN
    temporal_tdmulsign(esec, ens, ssec, sns, sign); es = TdS; en = TdN
    if (temporal_tdcmp(es, en, 0, 0) == 0) return fail("RangeError", "invalid rounding range")
    neg = sign < 0
    hasrem = (ds != 0 || dn != 0)
    absr = r1 < 0 ? 0 - r1 : r1
    q = absr / inc
    A = 2 * ds - es; B = 2 * dn - en
    c = temporal_cmp2(A, B)
    if (temporal_tdcmp(ds, dn, es, en) == 0) { res = q + 1 }
    else res = temporal_roundmag(q, c, hasrem, neg, mode)
    numid = temporal_pair_diffmag(dsec, dns, ssec, sns)
    denid = temporal_pair_diffmag(esec, ens, ssec, sns)
    totid = temporal_bigadd2(temporal_bigmul2(big_small(absr), denid), temporal_bigmul2(big_small(inc), numid))
    totv = temporal_bigratio(totid, denid)
    TnTotal = sign < 0 ? 0 - totv : totv
    if (res == q + 1) {
        TnExp = 1; TnSec = esec; TnNs = ens
        TnIdur = ey " " em " " ew " " ed " 0 0"
    } else {
        TnExp = 0; TnSec = ssec; TnNs = sns
        TnIdur = sy " " sm " " sw " " sd " 0 0"
    }
    return 1
}
# (a - b) * sign as time duration in TdS TdN (a,b epoch pairs)
function temporal_tdmulsign(s1, n1, s2, n2, sign,   ds, dn) {
    temporal_tdsub(s1, n1, s2, n2)
    if (sign < 0) {
        ds = TdS; dn = TdN
        if (dn == 0) { TdS = 0 - ds; TdN = 0 }
        else { TdS = 0 - ds - 1; TdN = 1000000000 - dn }
    }
}
function temporal_tdneg(s, n) {
    if (n == 0) { TdS = 0 - s; TdN = 0 }
    else { TdS = 0 - s - 1; TdN = 1000000000 - n }
}
function temporal_nudgetime(idur, dsec, dns, largest, inc, unit, mode,   a, y, mo, w, d, s, n, rs, rn, sgn, wd0, wd1, dd, df, dds, ddn, days, rem, remn, tmag) {
    split(idur, a, " ")
    y = a[1] + 0; mo = a[2] + 0; w = a[3] + 0; d = a[4] + 0
    s = a[5] + 0 + d * 86400; n = a[6] + 0
    sgn = temporal_tdsign(s, n)
    temporal_roundtd(s, n, inc, unit, mode)
    rs = TdS; rn = TdN
    # wholeDays: trunc toward zero of time / 86400
    temporal_mag(s, n); wd0 = int(TdS / 86400) * (sgn < 0 ? -1 : 1)
    temporal_mag(rs, rn); wd1 = int(TdS / 86400) * (temporal_tdsign(rs, rn) < 0 ? -1 : 1)
    dd = wd1 - wd0
    TnExp = (dd != 0 && ((dd < 0 ? -1 : 1) == sgn))
    temporal_tdsub(rs, rn, s, n)
    dds = TdS; ddn = TdN
    temporal_tdadd(dsec, dns, dds, ddn)
    TnSec = TdS; TnNs = TdN
    days = 0; remn = rn; rem = rs
    if (TpRank[largest] >= 6) { days = wd1; rem = rs - wd1 * 86400 }
    TnIdur = y " " mo " " w " " days " " rem " " remn
    TnTotal = 0
    return 1
}
function temporal_tdadd(s1, n1, s2, n2) { temporal_tdnorm(s1 + s2, n1 + n2) }
# ZonedTime nudge: for smallest unit <= hour with time zone
function temporal_nudgezoned(idur, inc, unit, mode,   a, y, mo, w, d, s, n, sign, sy, ssec, sns, esec, ens, ds, dn, ts, tn, rs, rn, bs, bn, dayDelta, ng) {
    split(idur, a, " ")
    y = a[1] + 0; mo = a[2] + 0; w = a[3] + 0; d = a[4] + 0
    s = a[5] + 0; n = a[6] + 0
    sign = temporal_idursign(idur)
    if (!temporal_adddate(TpOy, TpOmo, TpOd, y, mo, w, d, "constrain")) return 0
    if (!temporal_originep(TqY, TqMo, TqD)) return 0
    ssec = TqSec; sns = TqNs
    temporal_fromdays(date_days(TqY, TqMo, TqD) + sign)
    if (!temporal_originep(TqY, TqMo, TqD)) return 0
    esec = TqSec; ens = TqNs
    temporal_tdsub(esec, ens, ssec, sns); ds = TdS; dn = TdN
    temporal_roundtd(s, n, inc, unit, mode)
    rs = TdS; rn = TdN
    temporal_tdsub(rs, rn, ds, dn)
    bs = TdS; bn = TdN
    dayDelta = 0
    if (temporal_tdsign(bs, bn) != 0 - sign) {
        dayDelta = sign
        temporal_roundtd(bs, bn, inc, unit, mode)
        rs = TdS; rn = TdN
        temporal_tdadd(esec, ens, rs, rn)
    } else temporal_tdadd(ssec, sns, rs, rn)
    TnSec = TdS; TnNs = TdN
    TnExp = (dayDelta != 0)
    TnIdur = y " " mo " " w " " (d + dayDelta) " " rs " " rn
    TnTotal = 0
    return 1
}
function temporal_bubble(idur, nsec, nns, largest, smallest,   a, sign, r, unit, y, mo, w, d, ey, em, ew, ed, esec, ens, bs, bn, expand) {
    split(idur, a, " ")
    sign = temporal_idursign(idur)
    if (smallest == "year") return idur
    y = a[1] + 0; mo = a[2] + 0; w = a[3] + 0; d = a[4] + 0
    for (r = TpRank[smallest] + 1; r <= TpRank[largest]; r++) {
        unit = TpRankName[r]
        if (unit == "week" && largest != "week") continue
        if (unit == "year") { ey = y + sign; em = 0; ew = 0; ed = 0 }
        else if (unit == "month") { ey = y; em = mo + sign; ew = 0; ed = 0 }
        else if (unit == "week") { ey = y; em = mo; ew = w + sign; ed = 0 }
        else { ey = y; em = mo; ew = w; ed = d + sign }
        if (!temporal_adddate(TpOy, TpOmo, TpOd, ey, em, ew, ed, "constrain")) return ""
        if (!temporal_originep(TqY, TqMo, TqD)) return ""
        esec = TqSec; ens = TqNs
        temporal_tdsub(nsec, nns, esec, ens)
        bs = TdS; bn = TdN
        if (temporal_tdsign(bs, bn) * sign < 0) break
        y = ey; mo = em; w = ew; d = ed
    }
    return y " " mo " " w " " d " " (a[5]) " " (a[6])
}
# RoundRelativeDuration; origin set via temporal_origin.  returns idur or "" on error.
function temporal_rrd(idur, dsec, dns, largest, inc, smallest, mode,   irr, sign, res, nd, did) {
    irr = temporal_iscalunit(smallest) || (TpOtz != "" && smallest == "day")
    sign = temporal_idursign(idur)
    if (irr) { if (!temporal_nudgecal(idur, dsec, dns, inc, smallest, mode)) return "" }
    else if (TpOtz != "") { if (!temporal_nudgezoned(idur, inc, smallest, mode)) return "" }
    else { if (!temporal_nudgetime(idur, dsec, dns, largest, inc, smallest, mode)) return "" }
    res = TnIdur
    if (TnExp && smallest != "week") {
        nd = TnSec; did = TnNs
        res = temporal_bubble(res, nd, did, largest, temporal_larger(smallest, "day"))
        if (res == "") return ""
    }
    return res
}
# difference of two (sec,ns) epochs in time zone; internal duration (not rounded)
function temporal_diffzdt(s1, n1, s2, n2, tz, largest,   sg, a, b, sy, smo, sd, sh, smi, ss, sml, smc, sna, eh, emi, es, eml, emc, ena, corr, maxc, ok, ts, tn, id, is, ins, dd, ey, emo, ed, tsgn) {
    if (s1 == s2 && n1 == n2) return "0 0 0 0 0 0"
    if (TpRank[largest] <= 5) {
        temporal_tdsub(s2, n2, s1, n1)
        return "0 0 0 0 " TdS " " TdN
    }
    temporal_dtfromep(s1, n1, temporal_tzoff(tz, s1, n1))
    if (EX) return ""
    sy = TqY; smo = TqMo; sd = TqD; sh = TqH; smi = TqMi; ss = TqS; sml = TqMl; smc = TqMc; sna = TqNa
    temporal_dtfromep(s2, n2, temporal_tzoff(tz, s2, n2))
    ey = TqY; emo = TqMo; ed = TqD
    sg = temporal_tdcmp(s2, n2, s1, n1)
    maxc = sg == 1 ? 2 : 1
    corr = 0
    tsgn = temporal_tod(TqH, TqMi, TqS, TqMl, TqMc, TqNa) - temporal_tod(sh, smi, ss, sml, smc, sna)
    tsgn = tsgn > 0 ? 1 : (tsgn < 0 ? -1 : 0)
    if (tsgn == 0 - sg) corr++
    ok = 0
    while (corr <= maxc && !ok) {
        temporal_fromdays(date_days(ey, emo, ed) - corr * sg)
        id = TqY " " TqMo " " TqD
        if (!temporal_localtoinst(tz, TqY, TqMo, TqD, sh, smi, ss, sml, smc, sna, "compatible")) return ""
        temporal_tdsub(s2, n2, TqSec, TqNs); ts = TdS; tn = TdN
        if (sg != 0 - temporal_tdsign(ts, tn)) ok = 1
        corr++
    }
    split(id, b, " ")
    dd = temporal_diffdate(sy, smo, sd, b[1], b[2], b[3], temporal_larger(largest, "day"))
    split(dd, a, " ")
    return a[1] " " a[2] " " a[3] " " a[4] " " ts " " tn
}

# ---- dispatch ----
function temporal_call(name, self, argc, base, nt,   s, i, cls, mem, getter) {
    s = substr(name, 10)
    i = index(s, ".")
    if (i == 0) { cls = s; mem = "" }
    else { cls = substr(s, 1, i - 1); mem = substr(s, i + 1) }
    if (cls == "Now") return temporal_now(mem, argc, base)
    if (mem == "" && !nt) return fail("TypeError", "Constructor Temporal." cls " requires 'new'")
    if (cls == "Instant") return temporal_c_instant(mem, self, argc, base, nt)
    if (cls == "PlainDate") return temporal_c_date(mem, self, argc, base, nt)
    if (cls == "PlainTime") return temporal_c_time(mem, self, argc, base, nt)
    if (cls == "PlainDateTime") return temporal_c_dt(mem, self, argc, base, nt)
    if (cls == "PlainYearMonth") return temporal_c_ym(mem, self, argc, base, nt)
    if (cls == "PlainMonthDay") return temporal_c_md(mem, self, argc, base, nt)
    if (cls == "ZonedDateTime") return temporal_c_zdt(mem, self, argc, base, nt)
    if (cls == "Duration") return temporal_c_dur(mem, self, argc, base, nt)
    return 0
}
function temporal_this(self, cls) {
    if (!temporal_istype(self, cls)) { fail("TypeError", "receiver is not a Temporal." cls); return 0 }
    return 1
}
function temporal_valueof() { return fail("TypeError", "Temporal objects cannot be converted to primitives with valueOf; use compare or equals") }
# options argument that may be a string naming the unit
function temporal_optparam(v, key,   o) {
    if (T[v] == "string") {
        o = obj(NIL, "Object")
        define(o, str(key), v, "wec")
        return o
    }
    return temporal_optobj(v)
}
# GetDifferenceSettings -> TgLargest TgInc TgMode TgSmallest
function temporal_diffsettings(op, opts, group, disallowed, fsmall, slargest,   lu, inc, mode, su, dl) {
    lu = temporal_unitopt(opts, "largestUnit", ""); if (EX) return 0
    inc = temporal_roundinc(opts); if (EX) return 0
    mode = temporal_roundmode(opts, "trunc"); if (EX) return 0
    su = temporal_unitopt(opts, "smallestUnit", ""); if (EX) return 0
    if (!temporal_unitcheck(lu, group, 1)) return 0
    if (!temporal_unitcheck(su, group, 0)) return 0
    if (lu == "") lu = "auto"
    if (lu != "auto" && index(disallowed, " " lu " ") > 0) { fail("RangeError", "invalid largestUnit"); return 0 }
    if (su == "") su = fsmall
    if (index(disallowed, " " su " ") > 0) { fail("RangeError", "invalid smallestUnit"); return 0 }
    dl = temporal_larger(slargest, su)
    if (lu == "auto") lu = dl
    if (temporal_larger(lu, su) != lu) { fail("RangeError", "largestUnit must be larger than smallestUnit"); return 0 }
    if (temporal_maxdiv(su) > 0) { if (!temporal_valinc(inc, temporal_maxdiv(su), 0)) return 0 }
    if (op == "since") mode = temporal_negmode(mode)
    TgLargest = lu; TgInc = inc; TgMode = mode; TgSmallest = su
    return 1
}
# reject property bags that carry a calendar or time zone
function temporal_rejectcaltz(item,   v) {
    if (isobj(item) && substr(Kind[item], 1, 9) == "Temporal." && Kind[item] != "Temporal.Duration") { fail("TypeError", "unexpected Temporal object"); return 0 }
    v = get(item, str("calendar")); if (EX) return 0
    if (v != U) { fail("TypeError", "calendar is not allowed here"); return 0 }
    v = get(item, str("timeZone")); if (EX) return 0
    if (v != U) { fail("TypeError", "timeZone is not allowed here"); return 0 }
    return 1
}
function temporal_epochms(sec, ns) { return sec * 1000 + int(ns / 1000000) }
# BigInt <-> epoch pair
function temporal_bigtopair(id,   t, neg, d, low, hi, n) {
    t = big_text(id)
    neg = (substr(t, 1, 1) == "-")
    if (neg) t = substr(t, 2)
    n = length(t)
    if (n > 9) { hi = substr(t, 1, n - 9) + 0; low = substr(t, n - 8) + 0 }
    else { hi = 0; low = t + 0 }
    if (n > 24 || hi > 9007199254740991) { TqSec = 8640000000001; TqNs = 0; return }
    if (neg) { if (low > 0) { TqSec = 0 - hi - 1; TqNs = 1000000000 - low } else { TqSec = 0 - hi; TqNs = 0 } }
    else { TqSec = hi; TqNs = low }
}
function temporal_pairtobig(sec, ns,   t, neg) {
    neg = (sec < 0)
    temporal_mag(sec, ns)
    if (TdS > 0) t = temporal_fmt(TdS) sprintf("%09d", TdN)
    else t = temporal_fmt(TdN)
    if (neg && t != "0") t = "-" t
    return big_parse(t)
}
function temporal_tzdefault(   r) {
    if (TpTzDefault == "") {
        r = host_request("TZDEFAULT")
        if (host_error != "") { fail("RangeError", "no default time zone"); return "" }
        if (r == "Etc/UTC") r = "UTC"
        TpTzDefault = r
    }
    return TpTzDefault
}
function temporal_nowpair(   r) {
    r = host_request("NOW")
    if (host_error != "") { fail("Error", "clock unavailable"); return 0 }
    r += 0
    TqSec = date_floor(r / 1000); TqNs = (r - TqSec * 1000) * 1000000
    return 1
}
function temporal_now(mem, argc, base,   tz, a, v) {
    if (mem == "timeZoneId") return str(temporal_tzdefault())
    tz = ""
    if (mem == "plainDateTimeISO" || mem == "zonedDateTimeISO" || mem == "plainDateISO" || mem == "plainTimeISO") {
        v = arg(base, argc, 1)
        if (v == U) tz = temporal_tzdefault()
        else tz = temporal_tzfromvalue(v)
        if (EX) return U
    }
    if (!temporal_nowpair()) return U
    if (mem == "instant") return temporal_mkinst(TqSec, TqNs, 0)
    if (mem == "zonedDateTimeISO") return temporal_mkzdt(TqSec, TqNs, tz, 0)
    temporal_dtfromep(TqSec, TqNs, temporal_tzoff(tz, TqSec, TqNs))
    if (mem == "plainDateTimeISO") return temporal_mkdt(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    if (mem == "plainDateISO") return temporal_mkdate(TqY, TqMo, TqD, 0)
    return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
}

# ---- Instant ----
function temporal_instadd(sec, ns, ds, dn) {
    temporal_epnorm(sec + ds, ns + dn)
    return temporal_instok()
}
function temporal_c_instant(mem, self, argc, base, nt,   v, id, o, a, b, opts, ms, rec, sg, inc, mode, su, tz, r, prec, s, n, mx) {
    if (mem == "") {
        id = big_tobigint(arg(base, argc, 1)); if (EX) return U
        temporal_bigtopair(id)
        return temporal_mkinst(TqSec, TqNs, nt)
    }
    if (mem == "from") return temporal_toinstant(arg(base, argc, 1))
    if (mem == "fromEpochMilliseconds") {
        v = tonum(arg(base, argc, 1)); if (EX) return U
        if (v == NAN || v == PINF || v == NINF || !temporal_isint(N[v])) return fail("RangeError", "epoch milliseconds must be an integer")
        ms = N[v]
        if (ms > 8.64e15 || ms < -8.64e15) return fail("RangeError", "epoch milliseconds out of range")
        s = date_floor(ms / 1000)
        return temporal_mkinst(s, (ms - s * 1000) * 1000000, 0)
    }
    if (mem == "fromEpochNanoseconds") {
        id = big_tobigint(arg(base, argc, 1)); if (EX) return U
        temporal_bigtopair(id)
        return temporal_mkinst(TqSec, TqNs, 0)
    }
    if (mem == "compare") {
        o = temporal_toinstant(arg(base, argc, 1)); if (EX) return U
        v = temporal_toinstant(arg(base, argc, 2)); if (EX) return U
        return num(temporal_tdcmp(TpSec[o], TpNs[o], TpSec[v], TpNs[v]))
    }
    if (!temporal_this(self, "Instant")) return U
    if (mem == "get.epochMilliseconds") return num(temporal_epochms(TpSec[self], TpNs[self]))
    if (mem == "get.epochNanoseconds") return temporal_pairtobig(TpSec[self], TpNs[self])
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        split(rec, a, " ")
        if (a[1] != 0 || a[2] != 0 || a[3] != 0 || a[4] != 0) return fail("RangeError", "duration may not have date units")
        sg = mem == "add" ? 1 : -1
        temporal_tdfrom(sg * a[5], sg * a[6], sg * a[7], sg * a[8], sg * a[9], sg * a[10])
        if (!temporal_instadd(TpSec[self], TpNs[self], TdS, TdN)) return U
        return temporal_mkinst(TqSec, TqNs, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_toinstant(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "time", " ", "nanosecond", "second")) return U
        temporal_tdsub(TpSec[o], TpNs[o], TpSec[self], TpNs[self])
        temporal_roundtd(TdS, TdN, TgInc, TgSmallest, TgMode)
        r = temporal_tdtodur(TdS, TdN, TgLargest)
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "round") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "round requires options")
        opts = temporal_optparam(v, "smallestUnit"); if (EX) return U
        inc = temporal_roundinc(opts); if (EX) return U
        mode = temporal_roundmode(opts, "halfExpand"); if (EX) return U
        su = temporal_unitopt(opts, "smallestUnit", "!"); if (EX) return U
        if (!temporal_unitcheck(su, "time", 0)) return U
        mx = su == "hour" ? 24 : (su == "minute" ? 1440 : (su == "second" ? 86400 : (su == "millisecond" ? 86400000 : (su == "microsecond" ? 86400000000 : 86400000000000))))
        if (!temporal_valinc(inc, mx, 1)) return U
        temporal_roundinstant(TpSec[self], TpNs[self], inc, su, mode)
        return temporal_mkinst(TdS, TdN, 0)
    }
    if (mem == "equals") {
        o = temporal_toinstant(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_tdcmp(TpSec[self], TpNs[self], TpSec[o], TpNs[o]) == 0)
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        if (!temporal_tsopts(opts, "instant")) return U
        tz = ""
        if (TqTzOpt != U) { tz = temporal_tzfromvalue(TqTzOpt); if (EX) return U }
        prec = TqPrec
        temporal_roundinstant(TpSec[self], TpNs[self], TqPInc, TqPUnit, TqPMode)
        s = TdS; n = TdN
        if (!temporal_instwithin(s, n)) return fail("RangeError", "instant out of range")
        r = temporal_instring(s, n, tz, prec); if (EX) return U
        return str(r)
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_instring(TpSec[self], TpNs[self], "", "auto"))
    if (mem == "valueOf") return temporal_valueof()
    if (mem == "toZonedDateTimeISO") {
        tz = temporal_tzfromvalue(arg(base, argc, 1)); if (EX) return U
        return temporal_mkzdt(TpSec[self], TpNs[self], tz, 0)
    }
    return 0
}
# round epoch pair to unit/increment -> TdS TdN
function temporal_roundinstant(sec, ns, inc, unit, mode) {
    temporal_roundtd(sec, ns, inc, unit, mode, 1)
}

# ---- Duration ----
function temporal_durfield(o, i) { return TpDur[o, i] }
function temporal_reltoopt(opts,   v) {
    TqRel = ""
    if (!opts) return 1
    v = get(opts, str("relativeTo")); if (EX) return 0
    if (v == U) return 1
    return temporal_relto(v)
}
# relativeTo: TqRel = "zoned"|"plain"|"" ; zoned: TqRSec TqRNs TqRTz ; plain: TqRY TqRMo TqRD
function temporal_relto(v,   F, p, tz, y, m, d, ov, behaviour, offns, sod, h, mi, s, ml, mc, na, offo, matchmin, o) {
    if (isobj(v)) {
        if (temporal_istype(v, "ZonedDateTime")) { TqRel = "zoned"; TqRSec = TpSec[v]; TqRNs = TpNs[v]; TqRTz = TpTz[v]; return 1 }
        if (temporal_istype(v, "PlainDate") || temporal_istype(v, "PlainDateTime")) { TqRel = "plain"; TqRY = TpY[v]; TqRMo = TpMo[v]; TqRD = TpD[v]; return 1 }
        temporal_calprop(v); if (EX) return 0
        temporal_fields(v, "day hour microsecond millisecond minute month monthCode nanosecond offset second timeZone year", F); if (EX) return 0
        if (!temporal_resdate(F, "constrain")) return 0
        y = TqY; m = TqMo; d = TqD
        if (!temporal_restime(F, "constrain")) return 0
        h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
        if ("timeZone" in F) {
            tz = F["timeZone"]
            behaviour = "wall"; offns = 0
            if ("offset" in F) { behaviour = "option"; temporal_offstr(F["offset"]); offns = TqOff }
            if (!temporal_interp(y, m, d, h, mi, s, ml, mc, na, behaviour, offns, tz, "compatible", "reject", 0, 0)) return 0
            if (!temporal_instwithin(TqSec, TqNs)) { fail("RangeError", "relativeTo out of range"); return 0 }
            TqRel = "zoned"; TqRSec = TqSec; TqRNs = TqNs; TqRTz = tz
            return 1
        }
        if (!temporal_datewithin(y, m, d)) { fail("RangeError", "relativeTo date out of range"); return 0 }
        TqRel = "plain"; TqRY = y; TqRMo = m; TqRD = d
        return 1
    }
    if (T[v] != "string") { fail("TypeError", "relativeTo must be an object or string"); return 0 }
    if (!temporal_isoparse(text(v), "relative")) return 0
    y = TpP["Y"]; m = TpP["Mo"]; d = TpP["D"]
    if (TpP["tz"] != "") {
        tz = temporal_tzid(TpP["tz"]); if (EX) return 0
        behaviour = "wall"; offns = 0
        if (TpP["z"]) behaviour = "exact"
        else if (TpP["hasoff"]) { behaviour = "option"; offns = TpP["offns"] }
        matchmin = (behaviour == "option" && !TpP["offsub"])
        sod = !TpP["time"]
        if (!temporal_interp(y, m, d, TpP["H"], TpP["Mi"], TpP["S"], TpP["Ml"], TpP["Mc"], TpP["Na"], behaviour, offns, tz, "compatible", "reject", matchmin, sod)) return 0
        if (!temporal_instwithin(TqSec, TqNs)) { fail("RangeError", "relativeTo out of range"); return 0 }
        TqRel = "zoned"; TqRSec = TqSec; TqRNs = TqNs; TqRTz = tz
        return 1
    }
    if (TpP["z"]) { fail("RangeError", "UTC designator not allowed in relativeTo without time zone"); return 0 }
    if (!temporal_datewithin(y, m, d)) { fail("RangeError", "relativeTo date out of range"); return 0 }
    TqRel = "plain"; TqRY = y; TqRMo = m; TqRD = d
    return 1
}
# 24-hour-day time duration of a duration record -> TdS TdN
function temporal_td24(rec,   a) {
    split(rec, a, " ")
    temporal_tdfrom(a[4] * 24 + a[5], a[6], a[7], a[8], a[9], a[10])
}
# add duration to the zoned relativeTo: AddZonedDateTime -> TqSec TqNs
function temporal_zdtadd(sec, ns, tz, years, months, weeks, days, ts, tn, overflow,   y, m, d, h, mi, s, ml, mc, na) {
    if (years == 0 && months == 0 && weeks == 0 && days == 0) return temporal_instadd(sec, ns, ts, tn)
    temporal_dtfromep(sec, ns, temporal_tzoff(tz, sec, ns))
    if (EX) return 0
    y = TqY; m = TqMo; d = TqD; h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
    if (!temporal_adddate(y, m, d, years, months, weeks, days, overflow)) return 0
    if (!temporal_localtoinst(tz, TqY, TqMo, TqD, h, mi, s, ml, mc, na, "compatible")) return 0
    return temporal_instadd(TqSec, TqNs, ts, tn)
}
# relative setup: epoch pair of start (zoned) and origin
function temporal_durround(rec, largest, inc, smallest, mode,   a, idur, d0, tsec, tns, y, m, d, h, mi, s, ml, mc, na, dsec, dns, diff, ts, tn, res, tz, lu, sg) {
    split(rec, a, " ")
    if (a[1] == 0 && a[2] == 0 && a[3] == 0 && a[4] == 0 && a[5] == 0 && a[6] == 0 && a[7] == 0 && a[8] == 0 && a[9] == 0 && a[10] == 0) {
        if (TqRel == "zoned" && TpRank[largest] >= 6) {
            temporal_dtfromep(TqRSec, TqRNs, temporal_tzoff(TqRTz, TqRSec, TqRNs))
            if (!temporal_adddate(TqY, TqMo, TqD, 0, 0, 0, 1, "constrain")) return ""
        }
        return "0 0 0 0 0 0 0 0 0 0"
    }
    if (TqRel == "zoned") {
        tz = TqRTz
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        if (!temporal_zdtadd(TqRSec, TqRNs, tz, a[1], a[2], a[3], a[4], TdS, TdN, "constrain")) return ""
        dsec = TqSec; dns = TqNs
        if (TqRel == "zoned" && TpRank[largest] <= 5 && TpRank[smallest] <= 5) {
            temporal_tdsub(dsec, dns, TqRSec, TqRNs)
            temporal_roundtd(TdS, TdN, inc, smallest, mode)
            return temporal_tdtodur(TdS, TdN, largest)
        }
        diff = temporal_diffzdt(TqRSec, TqRNs, dsec, dns, tz, largest)
        if (EX || diff == "") return ""
        temporal_dtfromep(TqRSec, TqRNs, temporal_tzoff(tz, TqRSec, TqRNs))
        temporal_origin(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, tz)
        if (TqRel != "" && smallest == "nanosecond" && inc == 1) return temporal_idur2dur(diff, largest)
        res = temporal_rrd(diff, dsec, dns, largest, inc, smallest, mode)
        if (EX || res == "") return ""
        return temporal_idur2dur(res, largest)
    }
    if (TqRel == "plain") {
        temporal_td24(rec)
        tsec = TdS; tns = TdN
        if (!temporal_adddate(TqRY, TqRMo, TqRD, a[1], a[2], a[3], 0, "constrain")) return ""
        if (!temporal_datetimewithin(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0)) { fail("RangeError", "relativeTo date-time out of range"); return "" }
        # target = origin + (y, mo, w) then + 24h-day time
        y = TqY; m = TqMo; d = TqD
        temporal_localep(y, m, d, 0, 0, 0, 0, 0, 0)
        temporal_epnorm(TqSec + tsec, TqNs + tns)
        dsec = TqSec; dns = TqNs
        # target date-time as local registers
        temporal_dtfromep(dsec, dns, 0)
        # difference ISO date-time (origin midnight -> target)
        diff = temporal_diffdt(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0, TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, largest)
        if (EX || diff == "") return ""
        temporal_origin(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0, "")
        if (smallest == "nanosecond" && inc == 1) return temporal_idur2dur(diff, largest)
        res = temporal_rrd(diff, dsec, dns, largest, inc, smallest, mode)
        if (EX || res == "") return ""
        return temporal_idur2dur(res, largest)
    }
    return ""
}
# DifferenceISODateTime -> idur
function temporal_diffdt(y1, m1, d1, h1, mi1, s1, ml1, mc1, na1, y2, m2, d2, h2, mi2, s2, ml2, mc2, na2, largest,   x, tsg, dsg, ay, am, ad, tds, tdn, dd, a, dl) {
    x = temporal_tod(h2, mi2, s2, ml2, mc2, na2) - temporal_tod(h1, mi1, s1, ml1, mc1, na1)
    temporal_tdnorm(0, x)
    tds = TdS; tdn = TdN
    tsg = x > 0 ? 1 : (x < 0 ? -1 : 0)
    dsg = 0 - temporal_cmpdate(y1, m1, d1, y2, m2, d2)
    ay = y1; am = m1; ad = d1
    if (tsg == 0 - dsg && tsg != 0) {
        temporal_fromdays(date_days(y1, m1, d1) - tsg)
        ay = TqY; am = TqMo; ad = TqD
        temporal_tdnorm(tds - tsg * 86400, tdn)
        tds = TdS; tdn = TdN
    }
    dl = temporal_larger(largest, "day")
    dd = temporal_diffdate(ay, am, ad, y2, m2, d2, dl)
    split(dd, a, " ")
    if (TpRank[largest] < 6) {
        temporal_tdnorm(tds + a[4] * 86400, tdn)
        tds = TdS; tdn = TdN
        a[4] = 0
    }
    return a[1] " " a[2] " " a[3] " " a[4] " " tds " " tdn
}
function temporal_c_dur(mem, self, argc, base, nt,   i, rec, v, a, o, b, opts, r, x, one, two, relu, f, n, F, lu, su, inc, mode, any, dl, ds, c, tot, unit, idur, sg, prec, zero, rs, mx, srec, hasdate, tsec, tns, ul) {
    if (mem == "") {
        for (i = 1; i <= 10; i++) {
            v = arg(base, argc, i)
            a[i] = (v == U) ? 0 : temporal_intif(v)
            if (EX) return U
        }
        return temporal_mkdur(temporal_durfields(a), nt)
    }
    if (mem == "from") return temporal_todur(arg(base, argc, 1))
    if (mem == "compare") {
        one = temporal_todur(arg(base, argc, 1)); if (EX) return U
        two = temporal_todur(arg(base, argc, 2)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 3)); if (EX) return U
        if (!temporal_reltoopt(opts)) return U
        return num(temporal_durcompare(temporal_durrec(one), temporal_durrec(two)))
    }
    if (!temporal_this(self, "Duration")) return U
    if (substr(mem, 1, 4) == "get.") {
        mem = substr(mem, 5)
        for (i = 1; i <= 10; i++) if (TpDurName[i] == mem) return num(TpDur[self, i] + 0)
        if (mem == "sign") return num(temporal_dursign(temporal_durrec(self)))
        if (mem == "blank") return bool(temporal_dursign(temporal_durrec(self)) == 0)
        return 0
    }
    rec = temporal_durrec(self)
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "duration-like must be an object")
        split(rec, a, " ")
        split("4 5 9 8 6 2 10 7 3 1", F, " ")
        any = 0
        for (i = 1; i <= 10; i++) {
            x = get(v, str(TpDurName[F[i]])); if (EX) return U
            if (x == U) continue
            a[F[i]] = temporal_intif(x); if (EX) return U
            any = 1
        }
        if (!any) return fail("TypeError", "duration-like object has no duration properties")
        return temporal_mkdur(temporal_durfields(a), 0)
    }
    if (mem == "negated") return temporal_mkdur(temporal_durneg(rec), 0)
    if (mem == "abs") return temporal_mkdur(temporal_dursign(rec) < 0 ? temporal_durneg(rec) : rec, 0)
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        b = temporal_durrec(o)
        if (mem == "subtract") b = temporal_durneg(b)
        split(rec, a, " "); split(b, F, " ")
        if (a[1] != 0 || a[2] != 0 || a[3] != 0 || F[1] != 0 || F[2] != 0 || F[3] != 0) return fail("RangeError", "calendar units require relativeTo")
        dl = temporal_larger(temporal_defaultlargest(rec), temporal_defaultlargest(b))
        temporal_td24(rec); tsec = TdS; tns = TdN
        temporal_td24(b)
        temporal_tdadd(tsec, tns, TdS, TdN)
        if (!temporal_tdwithin(TdS, TdN)) return fail("RangeError", "duration out of range")
        return temporal_mkdur(temporal_tdtodur(TdS, TdN, dl), 0)
    }
    if (mem == "round") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "round requires options")
        opts = temporal_optparam(v, "smallestUnit"); if (EX) return U
        lu = temporal_unitopt(opts, "largestUnit", ""); if (EX) return U
        if (!temporal_reltoopt(opts)) return U
        inc = temporal_roundinc(opts); if (EX) return U
        mode = temporal_roundmode(opts, "halfExpand"); if (EX) return U
        su = temporal_unitopt(opts, "smallestUnit", ""); if (EX) return U
        if (!temporal_unitcheck(lu, "datetime", 1)) return U
        if (!temporal_unitcheck(su, "datetime", 0)) return U
        any = (su != "")
        if (su == "") su = "nanosecond"
        dl = temporal_larger(temporal_defaultlargest(rec), su)
        c = 0
        if (lu == "") lu = dl
        else if (lu == "auto") { c = 1; lu = dl }
        else c = 1
        if (!c && !any) return fail("RangeError", "largestUnit or smallestUnit is required")
        if (temporal_larger(lu, su) != lu) return fail("RangeError", "largestUnit must be larger than smallestUnit")
        if (temporal_maxdiv(su) > 0) { if (!temporal_valinc(inc, temporal_maxdiv(su), 0)) return U }
        if (inc > 1 && lu != su && TpRank[su] >= 6) return fail("RangeError", "roundingIncrement not allowed")
        if (TqRel != "") {
            r = temporal_durround(rec, lu, inc, su, mode)
            if (EX || r == "") return U
            return temporal_mkdur(r, 0)
        }
        split(rec, a, " ")
        if (a[1] != 0 || a[2] != 0 || a[3] != 0 || TpRank[lu] >= 7 || TpRank[su] >= 7) return fail("RangeError", "relativeTo is required for calendar units")
        temporal_td24(rec)
        temporal_roundtd(TdS, TdN, inc, su, mode)
        return temporal_mkdur(temporal_tdtodur(TdS, TdN, lu), 0)
    }
    if (mem == "total") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "total requires options")
        opts = temporal_optparam(v, "unit"); if (EX) return U
        if (!temporal_reltoopt(opts)) return U
        unit = temporal_unitopt(opts, "unit", "!"); if (EX) return U
        if (!temporal_unitcheck(unit, "datetime", 0)) return U
        return temporal_durtotal(rec, unit)
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        if (!temporal_tsopts(opts, "")) return U
        if (TqPrec == "minute") return fail("RangeError", "smallestUnit minute is not allowed")
        prec = TqPrec
        if (!(TqPUnit == "nanosecond" && TqPInc == 1)) {
            split(rec, a, " ")
            ul = temporal_defaultlargest(rec)
            if (TpRank[ul] > 6) ul = "day"
            temporal_td24(rec)
            temporal_roundtd(TdS, TdN, TqPInc, TqPUnit, TqPMode)
            dl = temporal_tdtodur(TdS, TdN, ul)
            split(dl, F, " ")
            rec = a[1] " " a[2] " " a[3] " " F[4] " " F[5] " " F[6] " " F[7] " " F[8] " " F[9] " " F[10]
        }
        if (!temporal_durvalid(rec)) return fail("RangeError", "invalid duration")
        return str(temporal_durstring(rec, prec))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_durstring(rec, "auto"))
    if (mem == "valueOf") return temporal_valueof()
    return 0
}
function temporal_durtotal(rec, unit,   a, idur, tsec, tns, dsec, dns, diff, res, y, m, d, sg, tot, u, tz) {
    split(rec, a, " ")
    if (TqRel == "zoned") {
        tz = TqRTz
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        if (!temporal_zdtadd(TqRSec, TqRNs, tz, a[1], a[2], a[3], a[4], TdS, TdN, "constrain")) return U
        dsec = TqSec; dns = TqNs
        diff = temporal_diffzdt(TqRSec, TqRNs, dsec, dns, tz, unit)
        if (EX || diff == "") return U
        temporal_dtfromep(TqRSec, TqRNs, temporal_tzoff(tz, TqRSec, TqRNs))
        temporal_origin(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, tz)
        return temporal_totalof(diff, dsec, dns, unit)
    }
    if (TqRel == "plain") {
        temporal_td24(rec)
        tsec = TdS; tns = TdN
        if (!temporal_adddate(TqRY, TqRMo, TqRD, a[1], a[2], a[3], 0, "constrain")) return U
        y = TqY; m = TqMo; d = TqD
        temporal_localep(y, m, d, 0, 0, 0, 0, 0, 0)
        temporal_epnorm(TqSec + tsec, TqNs + tns)
        dsec = TqSec; dns = TqNs
        temporal_dtfromep(dsec, dns, 0)
        if (!(TqRY == TqY && TqRMo == TqMo && TqRD == TqD && TqH == 0 && TqMi == 0 && TqS == 0 && TqMl == 0 && TqMc == 0 && TqNa == 0)) {
            if (!temporal_datetimewithin(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0) ||
                !temporal_datetimewithin(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa)) {
                fail("RangeError", "date-time out of range")
                return U
            }
        }
        diff = temporal_diffdt(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0, TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, unit)
        if (EX || diff == "") return U
        temporal_origin(TqRY, TqRMo, TqRD, 0, 0, 0, 0, 0, 0, "")
        return temporal_totalof(diff, dsec, dns, unit)
    }
    if (a[1] != 0 || a[2] != 0 || a[3] != 0 || TpRank[unit] >= 7) return fail("RangeError", "relativeTo is required for calendar units")
    temporal_td24(rec)
    return temporal_totaltd(TdS, TdN, unit)
}
function temporal_totaltd(s, n, unit,   sg, digs, val) {
    sg = temporal_tdsign(s, n)
    temporal_mag(s, n)
    digs = sprintf("%.0f", TdS) sprintf("%09.0f", TdN)
    if (unit == "nanosecond") return num(temporal_decimal_shift(digs, 0, sg < 0))
    if (unit == "microsecond") return num(temporal_decimal_shift(digs, 3, sg < 0))
    if (unit == "millisecond") return num(temporal_decimal_shift(digs, 6, sg < 0))
    if (unit == "second") return num(temporal_decimal_shift(digs, 9, sg < 0))
    if (unit == "minute") val = temporal_bigratio(big_parse(digs), big_small(60000000000))
    else if (unit == "hour") val = temporal_bigratio(big_parse(digs), big_small(3600000000000))
    else val = temporal_bigratio(big_parse(digs), big_small(86400000000000))
    if (sg < 0) val = 0 - val
    return num(val)
}
function temporal_totalof(idur, dsec, dns, unit,   a, s, n) {
    split(idur, a, " ")
    if (temporal_iscalunit(unit) || (TpOtz != "" && unit == "day")) {
        if (temporal_idursign(idur) == 0) {
            if (unit == "year") { if (!temporal_adddate(TpOy, TpOmo, TpOd, 1, 0, 0, 0, "constrain")) return U }
            else if (unit == "month") { if (!temporal_adddate(TpOy, TpOmo, TpOd, 0, 1, 0, 0, "constrain")) return U }
            else if (unit == "week") { if (!temporal_adddate(TpOy, TpOmo, TpOd, 0, 0, 1, 0, "constrain")) return U }
            else { if (!temporal_adddate(TpOy, TpOmo, TpOd, 0, 0, 0, 1, "constrain")) return U }
            if (!temporal_originep(TqY, TqMo, TqD)) return U
            return num(0)
        }
        if (!temporal_nudgecal(idur, dsec, dns, 1, unit, "trunc")) return U
        return num(TnTotal)
    }
    s = a[5] + 0 + a[4] * 86400; n = a[6] + 0
    return temporal_totaltd(s, n, unit)
}
# UnbalanceDateDurationRelative for a plain relativeTo; sets TdS/TdN, returns 1 on success
function temporal_unbalance_plain(rec,   a, d0, d1, days, r2) {
    split(rec, a, " ")
    if (!temporal_adddate(TqRY, TqRMo, TqRD, a[1], a[2], a[3], 0, "constrain")) return 0
    d0 = date_days(TqRY, TqRMo, TqRD)
    d1 = date_days(TqY, TqMo, TqD)
    days = a[4] + (d1 - d0)
    r2 = "0 0 0 " temporal_durformat(days) " " a[5] " " a[6] " " a[7] " " a[8] " " a[9] " " a[10]
    if (!temporal_durvalid(r2)) { fail("RangeError", "duration out of range"); return 0 }
    temporal_td24(r2)
    return 1
}
# compare two durations (needs relativeTo for calendar units)
function temporal_durcompare(r1, r2,   a, b, s1, n1, s2, n2, c1, c2, d1s, d1n) {
    if (r1 == r2) return 0
    split(r1, a, " "); split(r2, b, " ")
    if (a[1] != 0 || a[2] != 0 || a[3] != 0 || b[1] != 0 || b[2] != 0 || b[3] != 0) {
        if (TqRel == "") { fail("RangeError", "relativeTo is required to compare calendar durations"); return 0 }
        if (TqRel == "zoned") {
            temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
            if (!temporal_zdtadd(TqRSec, TqRNs, TqRTz, a[1], a[2], a[3], a[4], TdS, TdN, "constrain")) return 0
            s1 = TqSec; n1 = TqNs
            temporal_tdfrom(b[5], b[6], b[7], b[8], b[9], b[10])
            if (!temporal_zdtadd(TqRSec, TqRNs, TqRTz, b[1], b[2], b[3], b[4], TdS, TdN, "constrain")) return 0
            return temporal_tdcmp(s1, n1, TqSec, TqNs)
        }
        if (!temporal_unbalance_plain(r1)) return 0
        s1 = TdS; n1 = TdN
        if (!temporal_unbalance_plain(r2)) return 0
        return temporal_tdcmp(s1, n1, TdS, TdN)
    }
    if (TqRel == "zoned" && (a[4] != 0 || b[4] != 0)) {
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        if (!temporal_zdtadd(TqRSec, TqRNs, TqRTz, 0, 0, 0, a[4], TdS, TdN, "constrain")) return 0
        s1 = TqSec; n1 = TqNs
        temporal_tdfrom(b[5], b[6], b[7], b[8], b[9], b[10])
        if (!temporal_zdtadd(TqRSec, TqRNs, TqRTz, 0, 0, 0, b[4], TdS, TdN, "constrain")) return 0
        return temporal_tdcmp(s1, n1, TqSec, TqNs)
    }
    temporal_td24(r1); s1 = TdS; n1 = TdN
    temporal_td24(r2)
    return temporal_tdcmp(s1, n1, TdS, TdN)
}

# ---- calendar getters (ISO) ----
function temporal_weeksinyear(y,   p, q) {
    p = (y + date_floor(y / 4) - date_floor(y / 100) + date_floor(y / 400))
    p = p - 7 * date_floor(p / 7)
    q = y - 1
    q = (q + date_floor(q / 4) - date_floor(q / 100) + date_floor(q / 400))
    q = q - 7 * date_floor(q / 7)
    return (p == 4 || q == 3) ? 53 : 52
}
function temporal_dow(y, m, d,   z) {
    z = date_fdiv(date_days(y, m, d) + 3, 7)
    return DateR + 1
}
function temporal_doy(y, m, d) { return date_days(y, m, d) - date_days(y, 1, 1) + 1 }
function temporal_weekinfo(y, m, d,   wd, doy, w, yr) {
    wd = temporal_dow(y, m, d)
    doy = temporal_doy(y, m, d)
    w = date_floor((doy - wd + 10) / 7)
    yr = y
    if (w < 1) { yr = y - 1; w = temporal_weeksinyear(yr) }
    else if (w == 53 && temporal_weeksinyear(y) == 52) { w = 1; yr = y + 1 }
    TqWeek = w; TqWeekYear = yr
}
function temporal_dategetter(g, y, mo, d) {
    if (g == "calendarId") return str("iso8601")
    if (g == "era" || g == "eraYear") return U
    if (g == "year") return num(y)
    if (g == "month") return num(mo)
    if (g == "monthCode") return str("M" date_pad(mo, 2))
    if (g == "day") return num(d)
    if (g == "dayOfWeek") return num(temporal_dow(y, mo, d))
    if (g == "dayOfYear") return num(temporal_doy(y, mo, d))
    if (g == "weekOfYear") { temporal_weekinfo(y, mo, d); return num(TqWeek) }
    if (g == "yearOfWeek") { temporal_weekinfo(y, mo, d); return num(TqWeekYear) }
    if (g == "daysInWeek") return num(7)
    if (g == "daysInMonth") return num(date_dim(y, mo))
    if (g == "daysInYear") return num(date_isleap(y) ? 366 : 365)
    if (g == "monthsInYear") return num(12)
    if (g == "inLeapYear") return bool(date_isleap(y))
    return 0
}
function temporal_timegetter(g, h, mi, s, ml, mc, na) {
    if (g == "hour") return num(h)
    if (g == "minute") return num(mi)
    if (g == "second") return num(s)
    if (g == "millisecond") return num(ml)
    if (g == "microsecond") return num(mc)
    if (g == "nanosecond") return num(na)
    return 0
}
# date duration (y mo w d) with time-duration days merged in
function temporal_datedur(rec,   a, sg, dd) {
    split(rec, a, " ")
    temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
    sg = temporal_tdsign(TdS, TdN)
    temporal_mag(TdS, TdN)
    dd = int(TdS / 86400) * sg
    return a[1] " " a[2] " " a[3] " " (a[4] + dd)
}
function temporal_calarg(v,   s) {
    if (v == U) return 1
    if (T[v] != "string") { fail("TypeError", "calendar must be a string"); return 0 }
    s = text(v)
    if (tolower(s) == "iso8601") return 1
    fail("RangeError", "invalid calendar ID")
    return 0
}
function temporal_datestr(o, show) {
    return temporal_fmtdate(TpY[o], TpMo[o], TpD[o]) temporal_calann(show)
}
# merge partial fields over base for date/time fields. P: partial, B: base, list of names; result in M
function temporal_merge(P, B, list, M,   n, names, i, nm) {
    n = split(list, names, " ")
    for (i = 1; i <= n; i++) {
        nm = names[i]
        if (nm == "month" || nm == "monthCode") {
            if (("month" in P) || ("monthCode" in P)) { if (nm in P) M[nm] = P[nm] }
            else if (nm in B) M[nm] = B[nm]
        } else if (nm in P) M[nm] = P[nm]
        else if (nm in B) M[nm] = B[nm]
    }
}
function temporal_anyfield(P, list,   n, names, i) {
    n = split(list, names, " ")
    for (i = 1; i <= n; i++) if (names[i] in P) return 1
    return 0
}
function temporal_basedate(B, y, mo, d) {
    B["year"] = y; B["month"] = mo; B["monthCode"] = "M" date_pad(mo, 2); B["day"] = d
}
function temporal_basetime(B, h, mi, s, ml, mc, na) {
    B["hour"] = h; B["minute"] = mi; B["second"] = s; B["millisecond"] = ml; B["microsecond"] = mc; B["nanosecond"] = na
}

# ---- PlainDate ----
function temporal_c_date(mem, self, argc, base, nt,   y, mo, d, v, o, a, b, opts, rec, ov, sg, F, P, B, M, r, tm, tz, t, h, dr, dd, mode, tzv, c, cal) {
    if (mem == "") {
        y = temporal_int(arg(base, argc, 1)); if (EX) return U
        mo = temporal_int(arg(base, argc, 2)); if (EX) return U
        d = temporal_int(arg(base, argc, 3)); if (EX) return U
        if (!temporal_calarg(arg(base, argc, 4))) return U
        return temporal_mkdate(y, mo, d, nt)
    }
    if (mem == "from") return temporal_todate(arg(base, argc, 1), arg(base, argc, 2))
    if (mem == "compare") {
        o = temporal_todate(arg(base, argc, 1)); if (EX) return U
        v = temporal_todate(arg(base, argc, 2)); if (EX) return U
        return num(temporal_cmpdate(TpY[o], TpMo[o], TpD[o], TpY[v], TpMo[v], TpD[v]))
    }
    if (!temporal_this(self, "PlainDate")) return U
    y = TpY[self]; mo = TpMo[self]; d = TpD[self]
    if (substr(mem, 1, 4) == "get.") return temporal_dategetter(substr(mem, 5), y, mo, d)
    if (mem == "toPlainYearMonth") return temporal_mkym(y, mo, 1, 0)
    if (mem == "toPlainMonthDay") return temporal_mkmd(mo, d, 1972, 0)
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        if (mem == "subtract") rec = temporal_durneg(rec)
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        split(temporal_datedur(rec), a, " ")
        if (!temporal_adddate(y, mo, d, a[1], a[2], a[3], a[4], ov)) return U
        return temporal_mkdate(TqY, TqMo, TqD, 0)
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "date-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "day month monthCode year", P); if (EX) return U
        if (!temporal_anyfield(P, "day month monthCode year")) return fail("TypeError", "no date fields")
        temporal_basedate(B, y, mo, d)
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        temporal_merge(P, B, "day month monthCode year", M)
        if (!temporal_resdate(M, ov)) return U
        return temporal_mkdate(TqY, TqMo, TqD, 0)
    }
    if (mem == "withCalendar") {
        if (!temporal_calvalue(arg(base, argc, 1))) return U
        return temporal_mkdate(y, mo, d, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_todate(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "date", " ", "day", "day")) return U
        if (temporal_cmpdate(y, mo, d, TpY[o], TpMo[o], TpD[o]) == 0) return temporal_mkdur("0 0 0 0 0 0 0 0 0 0", 0)
        r = temporal_diffdate(y, mo, d, TpY[o], TpMo[o], TpD[o], TgLargest)
        if (TgSmallest != "day" || TgInc != 1) {
            temporal_origin(y, mo, d, 0, 0, 0, 0, 0, 0, "")
            temporal_localep(TpY[o], TpMo[o], TpD[o], 0, 0, 0, 0, 0, 0)
            split(r, a, " ")
            r = temporal_rrd(a[1] " " a[2] " " a[3] " " a[4] " 0 0", TqSec, TqNs, TgLargest, TgInc, TgSmallest, TgMode)
            if (EX || r == "") return U
        } else r = r " 0 0"
        r = temporal_idur2dur(r, "day")
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "equals") {
        o = temporal_todate(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_cmpdate(y, mo, d, TpY[o], TpMo[o], TpD[o]) == 0)
    }
    if (mem == "toPlainDateTime") {
        v = arg(base, argc, 1)
        if (v == U) return temporal_mkdt(y, mo, d, 0, 0, 0, 0, 0, 0, 0)
        o = temporal_totime(v, U); if (EX) return U
        return temporal_mkdt(y, mo, d, TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], 0)
    }
    if (mem == "toZonedDateTime") {
        v = arg(base, argc, 1)
        tm = U
        if (isobj(v) && !temporal_istype(v, "ZonedDateTime")) {
            tzv = get(v, str("timeZone")); if (EX) return U
            if (tzv == U) tz = temporal_tzfromvalue(v)
            else { tz = temporal_tzfromvalue(tzv); if (EX) return U; tm = get(v, str("plainTime")) }
        } else tz = temporal_tzfromvalue(v)
        if (EX) return U
        if (tm == U) {
            if (!temporal_startofday(tz, y, mo, d)) return U
        } else {
            tm = temporal_totime(tm, U); if (EX) return U
            if (!temporal_localtoinst(tz, y, mo, d, TpH[tm], TpMi[tm], TpS[tm], TpMl[tm], TpMc[tm], TpNa[tm], "compatible")) return U
        }
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        c = temporal_calshow(opts); if (EX) return U
        return str(temporal_datestr(self, c))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_datestr(self, "auto"))
    if (mem == "valueOf") return temporal_valueof()
    return 0
}

# ---- PlainTime ----
function temporal_timeargs(argc, base, T6,   i, v) {
    for (i = 1; i <= 6; i++) {
        v = arg(base, argc, i)
        T6[i] = (v == U) ? 0 : temporal_int(v)
        if (EX) return 0
    }
    return 1
}
function temporal_tstr(o, prec) {
    return temporal_fmttime(TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], prec)
}
function temporal_todns(o) { return temporal_tod(TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o]) }
function temporal_c_time(mem, self, argc, base, nt,   a, b, v, o, opts, ov, P, B, M, rec, sg, x, inc, mode, su, mx, r, tod, tdd) {
    if (mem == "") {
        if (!temporal_timeargs(argc, base, a)) return U
        return temporal_mktime(a[1], a[2], a[3], a[4], a[5], a[6], nt)
    }
    if (mem == "from") return temporal_totime(arg(base, argc, 1), arg(base, argc, 2))
    if (mem == "compare") {
        o = temporal_totime(arg(base, argc, 1)); if (EX) return U
        v = temporal_totime(arg(base, argc, 2)); if (EX) return U
        x = temporal_todns(o) - temporal_todns(v)
        return num(x > 0 ? 1 : (x < 0 ? -1 : 0))
    }
    if (!temporal_this(self, "PlainTime")) return U
    if (substr(mem, 1, 4) == "get.") return temporal_timegetter(substr(mem, 5), TpH[self], TpMi[self], TpS[self], TpMl[self], TpMc[self], TpNa[self])
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        if (mem == "subtract") rec = temporal_durneg(rec)
        split(rec, a, " ")
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        tdd = date_fdiv(TdS, 86400)
        x = DateR * 1000000000 + TdN + temporal_todns(self)
        x = x - 86400000000000 * date_floor(x / 86400000000000)
        temporal_todsplit(x)
        return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "time-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "hour microsecond millisecond minute nanosecond second", P); if (EX) return U
        if (!temporal_anyfield(P, "hour microsecond millisecond minute nanosecond second")) return fail("TypeError", "no time fields")
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        temporal_basetime(B, TpH[self], TpMi[self], TpS[self], TpMl[self], TpMc[self], TpNa[self])
        temporal_merge(P, B, "hour microsecond millisecond minute nanosecond second", M)
        if (!temporal_restime(M, ov)) return U
        return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_totime(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "time", " ", "nanosecond", "hour")) return U
        temporal_tdnorm(0, temporal_todns(o) - temporal_todns(self))
        temporal_roundtd(TdS, TdN, TgInc, TgSmallest, TgMode)
        r = temporal_tdtodur(TdS, TdN, TgLargest)
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "round") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "round requires options")
        opts = temporal_optparam(v, "smallestUnit"); if (EX) return U
        inc = temporal_roundinc(opts); if (EX) return U
        mode = temporal_roundmode(opts, "halfExpand"); if (EX) return U
        su = temporal_unitopt(opts, "smallestUnit", "!"); if (EX) return U
        if (!temporal_unitcheck(su, "time", 0)) return U
        if (!temporal_valinc(inc, temporal_maxdiv(su), 0)) return U
        tod = temporal_roundtod(temporal_todns(self), su, inc, mode == "" ? "halfExpand" : mode)
        temporal_todsplit(tod)
        return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (mem == "equals") {
        o = temporal_totime(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_todns(self) == temporal_todns(o))
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        if (!temporal_tsopts(opts, "")) return U
        tod = temporal_roundtod(temporal_todns(self), TqPUnit, TqPInc, TqPMode)
        temporal_todsplit(tod)
        return str(temporal_fmttime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, TqPrec))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_tstr(self, "auto"))
    if (mem == "valueOf") return temporal_valueof()
    return 0
}

# ---- PlainDateTime ----
function temporal_dtstr(o, prec, show) {
    return temporal_fmtdate(TpY[o], TpMo[o], TpD[o]) "T" temporal_fmttime(TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], prec) temporal_calann(show)
}
function temporal_dtcmp(o1, o2,   c, x) {
    c = temporal_cmpdate(TpY[o1], TpMo[o1], TpD[o1], TpY[o2], TpMo[o2], TpD[o2])
    if (c != 0) return c
    x = temporal_todns(o1) - temporal_todns(o2)
    return x > 0 ? 1 : (x < 0 ? -1 : 0)
}
# AddISODateTime -> TqY.. registers; returns 1 / 0
function temporal_dtadd(y, mo, d, h, mi, s, ml, mc, na, years, months, weeks, days, ts, tn, ov,   tod, q, dq, tot, nd, ny, nm, nday) {
    tod = temporal_tod(h, mi, s, ml, mc, na)
    dq = date_fdiv(ts, 86400)
    tot = tod + DateR * 1000000000 + tn
    q = date_fdiv(tot, 86400000000000)
    tot = DateR
    if (!temporal_adddate(y, mo, d, years, months, weeks, days + dq + q, ov)) return 0
    ny = TqY; nm = TqMo; nday = TqD
    temporal_todsplit(tot)
    TqY = ny; TqMo = nm; TqD = nday
    if (!temporal_datetimewithin(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa)) { fail("RangeError", "date-time out of range"); return 0 }
    return 1
}
function temporal_c_dt(mem, self, argc, base, nt,   a, b, v, o, opts, ov, P, B, M, rec, y, mo, d, h, mi, s, ml, mc, na, r, inc, mode, su, tz, dis, c, tod, tm, i, ds, tdd, mx, sg, dr, e1, e2, dest1, dest2) {
    if (mem == "") {
        y = temporal_int(arg(base, argc, 1)); if (EX) return U
        mo = temporal_int(arg(base, argc, 2)); if (EX) return U
        d = temporal_int(arg(base, argc, 3)); if (EX) return U
        for (i = 4; i <= 9; i++) {
            v = arg(base, argc, i)
            a[i] = (v == U) ? 0 : temporal_int(v)
            if (EX) return U
        }
        if (!temporal_calarg(arg(base, argc, 10))) return U
        return temporal_mkdt(y, mo, d, a[4], a[5], a[6], a[7], a[8], a[9], nt)
    }
    if (mem == "from") return temporal_todt(arg(base, argc, 1), arg(base, argc, 2))
    if (mem == "compare") {
        o = temporal_todt(arg(base, argc, 1)); if (EX) return U
        v = temporal_todt(arg(base, argc, 2)); if (EX) return U
        return num(temporal_dtcmp(o, v))
    }
    if (!temporal_this(self, "PlainDateTime")) return U
    y = TpY[self]; mo = TpMo[self]; d = TpD[self]
    h = TpH[self]; mi = TpMi[self]; s = TpS[self]; ml = TpMl[self]; mc = TpMc[self]; na = TpNa[self]
    if (substr(mem, 1, 4) == "get.") {
        v = temporal_timegetter(substr(mem, 5), h, mi, s, ml, mc, na)
        if (v) return v
        return temporal_dategetter(substr(mem, 5), y, mo, d)
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "date-time-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "day hour microsecond millisecond minute month monthCode nanosecond second year", P); if (EX) return U
        if (!temporal_anyfield(P, "day hour microsecond millisecond minute month monthCode nanosecond second year")) return fail("TypeError", "no date-time fields")
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        temporal_basedate(B, y, mo, d)
        temporal_basetime(B, h, mi, s, ml, mc, na)
        temporal_merge(P, B, "day hour microsecond millisecond minute month monthCode nanosecond second year", M)
        if (!temporal_resdate(M, ov)) return U
        y = TqY; mo = TqMo; d = TqD
        if (!temporal_restime(M, ov)) return U
        return temporal_mkdt(y, mo, d, TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (mem == "withPlainTime") {
        v = arg(base, argc, 1)
        if (v == U) return temporal_mkdt(y, mo, d, 0, 0, 0, 0, 0, 0, 0)
        o = temporal_totime(v, U); if (EX) return U
        return temporal_mkdt(y, mo, d, TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], 0)
    }
    if (mem == "withCalendar") {
        if (!temporal_calvalue(arg(base, argc, 1))) return U
        return temporal_mkdt(y, mo, d, h, mi, s, ml, mc, na, 0)
    }
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        if (mem == "subtract") rec = temporal_durneg(rec)
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        split(rec, a, " ")
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        if (!temporal_dtadd(y, mo, d, h, mi, s, ml, mc, na, a[1], a[2], a[3], a[4], TdS, TdN, ov)) return U
        return temporal_mkdt(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_todt(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "datetime", " ", "nanosecond", "day")) return U
        if (temporal_dtcmp(self, o) == 0) return temporal_mkdur("0 0 0 0 0 0 0 0 0 0", 0)
        r = temporal_diffdt(y, mo, d, h, mi, s, ml, mc, na, TpY[o], TpMo[o], TpD[o], TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], TgLargest)
        if (!(TgSmallest == "nanosecond" && TgInc == 1)) {
            temporal_origin(y, mo, d, h, mi, s, ml, mc, na, "")
            temporal_localep(TpY[o], TpMo[o], TpD[o], TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o])
            r = temporal_rrd(r, TqSec, TqNs, TgLargest, TgInc, TgSmallest, TgMode)
            if (EX || r == "") return U
        }
        r = temporal_idur2dur(r, TgLargest)
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "round") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "round requires options")
        opts = temporal_optparam(v, "smallestUnit"); if (EX) return U
        inc = temporal_roundinc(opts); if (EX) return U
        mode = temporal_roundmode(opts, "halfExpand"); if (EX) return U
        su = temporal_unitopt(opts, "smallestUnit", "!"); if (EX) return U
        if (su != "day") { if (!temporal_unitcheck(su, "time", 0)) return U }
        if (su == "day") { if (!temporal_valinc(inc, 1, 1)) return U }
        else if (!temporal_valinc(inc, temporal_maxdiv(su), 0)) return U
        tod = temporal_roundtod(temporal_tod(h, mi, s, ml, mc, na), su, inc, mode)
        c = TqCarry
        temporal_todsplit(tod)
        tm = TqH " " TqMi " " TqS " " TqMl " " TqMc " " TqNa
        split(tm, b, " ")
        if (c) { temporal_fromdays(date_days(y, mo, d) + 1); y = TqY; mo = TqMo; d = TqD }
        return temporal_mkdt(y, mo, d, b[1], b[2], b[3], b[4], b[5], b[6], 0)
    }
    if (mem == "equals") {
        o = temporal_todt(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_dtcmp(self, o) == 0)
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        c = temporal_calshow(opts); if (EX) return U
        if (!temporal_tsopts(opts, "")) return U
        tod = temporal_roundtod(temporal_tod(h, mi, s, ml, mc, na), TqPUnit, TqPInc, TqPMode)
        ds = TqCarry
        temporal_todsplit(tod)
        tm = temporal_fmttime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, TqPrec)
        if (ds) { temporal_fromdays(date_days(y, mo, d) + 1); y = TqY; mo = TqMo; d = TqD }
        if (!temporal_datetimewithin(y, mo, d, TqH, TqMi, TqS, TqMl, TqMc, TqNa)) return fail("RangeError", "date-time out of range")
        return str(temporal_fmtdate(y, mo, d) "T" tm temporal_calann(c))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_dtstr(self, "auto", "auto"))
    if (mem == "valueOf") return temporal_valueof()
    if (mem == "toZonedDateTime") {
        tz = temporal_tzfromvalue(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        dis = temporal_disamb(opts); if (EX) return U
        if (!temporal_localtoinst(tz, y, mo, d, h, mi, s, ml, mc, na, dis)) return U
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "toPlainDate") return temporal_mkdate(y, mo, d, 0)
    if (mem == "toPlainTime") return temporal_mktime(h, mi, s, ml, mc, na, 0)
    return 0
}

# ---- PlainYearMonth ----
function temporal_ymstr(o, show) {
    if (show == "always" || show == "critical") return temporal_fmtdate(TpY[o], TpMo[o], TpD[o]) temporal_calann(show)
    return temporal_fmtyear(TpY[o]) "-" date_pad(TpMo[o], 2)
}
function temporal_c_ym(mem, self, argc, base, nt,   y, mo, d, v, o, a, b, opts, ov, P, B, M, rec, r, c, ref, dd, F, sg, y2, m2) {
    if (mem == "") {
        y = temporal_int(arg(base, argc, 1)); if (EX) return U
        mo = temporal_int(arg(base, argc, 2)); if (EX) return U
        if (!temporal_calarg(arg(base, argc, 3))) return U
        v = arg(base, argc, 4)
        ref = (v == U) ? 1 : temporal_int(v); if (EX) return U
        return temporal_mkym(y, mo, ref, nt)
    }
    if (mem == "from") return temporal_toym(arg(base, argc, 1), arg(base, argc, 2))
    if (mem == "compare") {
        o = temporal_toym(arg(base, argc, 1)); if (EX) return U
        v = temporal_toym(arg(base, argc, 2)); if (EX) return U
        return num(temporal_cmpdate(TpY[o], TpMo[o], TpD[o], TpY[v], TpMo[v], TpD[v]))
    }
    if (!temporal_this(self, "PlainYearMonth")) return U
    y = TpY[self]; mo = TpMo[self]; d = TpD[self]
    if (substr(mem, 1, 4) == "get.") {
        r = substr(mem, 5)
        if (r == "day" || r == "dayOfWeek" || r == "dayOfYear" || r == "weekOfYear" || r == "yearOfWeek" || r == "daysInWeek") return 0
        return temporal_dategetter(r, y, mo, d)
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "year-month-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "month monthCode year", P); if (EX) return U
        if (!temporal_anyfield(P, "month monthCode year")) return fail("TypeError", "no year-month fields")
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        temporal_basedate(B, y, mo, 1)
        temporal_merge(P, B, "month monthCode year", M)
        c = temporal_fmonth(M); if (EX) return U
        if (!temporal_regdate(M["year"], c, 1, ov)) return U
        return temporal_mkym(TqY, TqMo, 1, 0)
    }
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        if (mem == "subtract") rec = temporal_durneg(rec)
        sg = temporal_dursign(rec)
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        if (!temporal_datewithin(y, mo, 1)) return fail("RangeError", "date out of range")
        split(rec, a, " ")
        if (a[3] != 0 || a[4] != 0 || a[5] != 0 || a[6] != 0 || a[7] != 0 || a[8] != 0 || a[9] != 0 || a[10] != 0)
            return fail("RangeError", "duration has units smaller than month")
        if (!temporal_adddate(y, mo, 1, a[1], a[2], 0, 0, "constrain")) return U
        return temporal_mkym(TqY, TqMo, 1, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_toym(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "date", " week day ", "month", "year")) return U
        y2 = TpY[o]; m2 = TpMo[o]
        if (y == y2 && mo == m2) return temporal_mkdur("0 0 0 0 0 0 0 0 0 0", 0)
        if (!temporal_datewithin(y, mo, 1) || !temporal_datewithin(y2, m2, 1)) return fail("RangeError", "date out of range")
        r = temporal_diffdate(y, mo, 1, y2, m2, 1, TgLargest)
        split(r, a, " ")
        r = a[1] " " a[2] " 0 0 0 0"
        if (TgSmallest != "month" || TgInc != 1) {
            temporal_origin(y, mo, 1, 0, 0, 0, 0, 0, 0, "")
            temporal_localep(y2, m2, 1, 0, 0, 0, 0, 0, 0)
            r = temporal_rrd(r, TqSec, TqNs, TgLargest, TgInc, TgSmallest, TgMode)
            if (EX || r == "") return U
        }
        r = temporal_idur2dur(r, TgLargest)
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "equals") {
        o = temporal_toym(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_cmpdate(y, mo, d, TpY[o], TpMo[o], TpD[o]) == 0)
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        c = temporal_calshow(opts); if (EX) return U
        return str(temporal_ymstr(self, c))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_ymstr(self, "auto"))
    if (mem == "valueOf") return temporal_valueof()
    if (mem == "toPlainDate") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "item must be an object")
        temporal_fields(v, "day", P); if (EX) return U
        if (!("day" in P)) return fail("TypeError", "day is required")
        P["year"] = y; P["month"] = mo
        if (!temporal_resdate(P, "constrain")) return U
        return temporal_mkdate(TqY, TqMo, TqD, 0)
    }
    return 0
}

# ---- PlainMonthDay ----
function temporal_mdstr(o, show) {
    if (show == "always" || show == "critical") return temporal_fmtdate(TpY[o], TpMo[o], TpD[o]) temporal_calann(show)
    return date_pad(TpMo[o], 2) "-" date_pad(TpD[o], 2)
}
function temporal_c_md(mem, self, argc, base, nt,   y, mo, d, v, o, opts, ov, P, M, B, c, ref, m) {
    if (mem == "") {
        mo = temporal_int(arg(base, argc, 1)); if (EX) return U
        d = temporal_int(arg(base, argc, 2)); if (EX) return U
        if (!temporal_calarg(arg(base, argc, 3))) return U
        v = arg(base, argc, 4)
        ref = (v == U) ? 1972 : temporal_int(v); if (EX) return U
        return temporal_mkmd(mo, d, ref, nt)
    }
    if (mem == "from") return temporal_tomd(arg(base, argc, 1), arg(base, argc, 2))
    if (!temporal_this(self, "PlainMonthDay")) return U
    y = TpY[self]; mo = TpMo[self]; d = TpD[self]
    if (substr(mem, 1, 4) == "get.") {
        c = substr(mem, 5)
        if (c == "calendarId") return str("iso8601")
        if (c == "monthCode") return str("M" date_pad(mo, 2))
        if (c == "day") return num(d)
        return 0
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "month-day-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "day month monthCode year", P); if (EX) return U
        if (!temporal_anyfield(P, "day month monthCode year")) return fail("TypeError", "no month-day fields")
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        B["monthCode"] = "M" date_pad(mo, 2); B["day"] = d
        temporal_merge(P, B, "day month monthCode year", M)
        m = temporal_fmonth(M); if (EX) return U
        ref = ("year" in M) ? M["year"] : 1972
        if (!temporal_regdate(ref, m, M["day"], ov)) return U
        return temporal_mkmd(TqMo, TqD, 1972, 0)
    }
    if (mem == "equals") {
        o = temporal_tomd(arg(base, argc, 1)); if (EX) return U
        return bool(mo == TpMo[o] && d == TpD[o] && y == TpY[o])
    }
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        c = temporal_calshow(opts); if (EX) return U
        return str(temporal_mdstr(self, c))
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_mdstr(self, "auto"))
    if (mem == "valueOf") return temporal_valueof()
    if (mem == "toPlainDate") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "item must be an object")
        temporal_fields(v, "year", P); if (EX) return U
        if (!("year" in P)) return fail("TypeError", "year is required")
        P["month"] = mo; P["day"] = d
        if (!temporal_resdate(P, "constrain")) return U
        return temporal_mkdate(TqY, TqMo, TqD, 0)
    }
    return 0
}

# ---- ZonedDateTime ----
function temporal_tzeq(a, b) {
    if (temporal_isoffset(a) || temporal_isoffset(b)) return a == b
    return tolower(a) == tolower(b)
}
function temporal_zstr(o, show, showoff, showtz, prec, unit, inc, mode,   sec, ns, off, offr, out, tz) {
    temporal_roundinstant(TpSec[o], TpNs[o], inc, unit, mode)
    sec = TdS; ns = TdN
    if (!temporal_instwithin(sec, ns)) { fail("RangeError", "instant out of range"); return "" }
    tz = TpTz[o]
    off = temporal_tzoff(tz, sec, ns)
    if (EX) return ""
    temporal_dtfromep(sec, ns, off)
    out = temporal_fmtdate(TqY, TqMo, TqD) "T" temporal_fmttime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, prec)
    if (showoff != "never") {
        offr = temporal_roundns(off + 86400000000000, 60000000000, "halfExpand") - 86400000000000
        out = out temporal_fmtoffset(offr, 0)
    }
    if (showtz != "never") out = out "[" (showtz == "critical" ? "!" : "") tz "]"
    return out temporal_calann(show)
}
# next/previous offset transition: sets TqSec TqNs, returns 1 if found
function temporal_transition(tz, sec, ns, dir,   ms, cur, lo, hi, step, mid, n, lim, t) {
    if (temporal_isoffset(tz)) return 0
    ms = sec * 1000 + int(ns / 1000000)
    cur = temporal_tzoff(tz, sec, ns)
    if (EX) return 0
    step = 90 * 86400000
    lim = dir > 0 ? 30 * 4 : 160 * 4
    lo = ms
    for (n = 0; n < lim; n++) {
        hi = lo + dir * step
        t = temporal_tzoff(tz, date_floor(hi / 1000), (hi - date_floor(hi / 1000) * 1000) * 1000000)
        if (EX) return 0
        if (t != cur) {
            # binary search between lo (same offset) and hi (different)
            while ((dir > 0 ? hi - lo : lo - hi) > 1) {
                mid = date_floor((lo + hi) / 2)
                t = temporal_tzoff(tz, date_floor(mid / 1000), (mid - date_floor(mid / 1000) * 1000) * 1000000)
                if (EX) return 0
                if (t != cur) hi = mid
                else lo = mid
            }
            if (dir > 0) ms = hi
            else ms = lo + 1 - 1 + 0
            if (dir < 0) ms = lo + 1
            TqSec = date_floor(ms / 1000); TqNs = (ms - TqSec * 1000) * 1000000
            if (dir < 0) { TqSec = date_floor((hi + 1) / 1000); TqNs = ((hi + 1) - TqSec * 1000) * 1000000 }
            return 1
        }
        lo = hi
        if (lo > 8.64e15 || lo < -8.64e15) return 0
    }
    return 0
}
function temporal_c_zdt(mem, self, argc, base, nt,   id, tz, v, o, a, b, opts, ov, P, B, M, rec, r, c, sg, y, mo, d, h, mi, s, ml, mc, na, off, dis, offo, inc, mode, su, tod, dsec, dns, es, en, ds, dn, dir, i, cmpv, tm, ssec, sns, tsec, tns, x) {
    if (mem == "") {
        id = big_tobigint(arg(base, argc, 1)); if (EX) return U
        temporal_bigtopair(id)
        a[1] = TqSec; a[2] = TqNs
        v = arg(base, argc, 2)
        if (T[v] != "string") return fail("TypeError", "time zone must be a string")
        tz = temporal_tzid(text(v)); if (EX) return U
        if (!temporal_calarg(arg(base, argc, 3))) return U
        return temporal_mkzdt(a[1], a[2], tz, nt)
    }
    if (mem == "from") return temporal_tozdt(arg(base, argc, 1), arg(base, argc, 2))
    if (mem == "compare") {
        o = temporal_tozdt(arg(base, argc, 1)); if (EX) return U
        v = temporal_tozdt(arg(base, argc, 2)); if (EX) return U
        return num(temporal_tdcmp(TpSec[o], TpNs[o], TpSec[v], TpNs[v]))
    }
    if (!temporal_this(self, "ZonedDateTime")) return U
    tz = TpTz[self]
    if (substr(mem, 1, 4) == "get.") {
        c = substr(mem, 5)
        if (c == "calendarId") return str("iso8601")
        if (c == "timeZoneId") return str(tz)
        if (c == "epochMilliseconds") return num(temporal_epochms(TpSec[self], TpNs[self]))
        if (c == "epochNanoseconds") return temporal_pairtobig(TpSec[self], TpNs[self])
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        if (c == "offsetNanoseconds") return num(off)
        if (c == "offset") return str(temporal_fmtoffset(off, 1))
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        if (c == "hoursInDay") {
            y = TqY; mo = TqMo; d = TqD
            if (!temporal_startofday(tz, y, mo, d)) return U
            ssec = TqSec; sns = TqNs
            temporal_fromdays(date_days(y, mo, d) + 1)
            if (!temporal_startofday(tz, TqY, TqMo, TqD)) return U
            temporal_tdsub(TqSec, TqNs, ssec, sns)
            return num((TdS + TdN / 1000000000) / 3600)
        }
        v = temporal_timegetter(c, TqH, TqMi, TqS, TqMl, TqMc, TqNa)
        if (v) return v
        return temporal_dategetter(c, TqY, TqMo, TqD)
    }
    if (mem == "with") {
        v = arg(base, argc, 1)
        if (!isobj(v)) return fail("TypeError", "zoned-date-time-like must be an object")
        if (!temporal_rejectcaltz(v)) return U
        temporal_fields(v, "day hour microsecond millisecond minute month monthCode nanosecond offset second year", P); if (EX) return U
        if (!temporal_anyfield(P, "day hour microsecond millisecond minute month monthCode nanosecond offset second year")) return fail("TypeError", "no zoned date-time fields")
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        dis = temporal_disamb(opts); if (EX) return U
        offo = temporal_offopt(opts, "prefer"); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        temporal_basedate(B, TqY, TqMo, TqD)
        temporal_basetime(B, TqH, TqMi, TqS, TqMl, TqMc, TqNa)
        B["offset"] = temporal_fmtoffset(off, 1)
        temporal_merge(P, B, "day hour microsecond millisecond minute month monthCode nanosecond second year", M)
        if (!temporal_resdate(M, ov)) return U
        y = TqY; mo = TqMo; d = TqD
        if (!temporal_restime(M, ov)) return U
        h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
        c = ("offset" in P) ? P["offset"] : B["offset"]
        temporal_offstr(c)
        if (!temporal_interp(y, mo, d, h, mi, s, ml, mc, na, "option", TqOff, tz, dis, offo, 0, 0)) return U
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "withPlainTime") {
        v = arg(base, argc, 1)
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        y = TqY; mo = TqMo; d = TqD
        if (v == U) { if (!temporal_startofday(tz, y, mo, d)) return U }
        else {
            o = temporal_totime(v, U); if (EX) return U
            if (!temporal_localtoinst(tz, y, mo, d, TpH[o], TpMi[o], TpS[o], TpMl[o], TpMc[o], TpNa[o], "compatible")) return U
        }
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "withTimeZone") {
        c = temporal_tzfromvalue(arg(base, argc, 1)); if (EX) return U
        return temporal_mkzdt(TpSec[self], TpNs[self], c, 0)
    }
    if (mem == "withCalendar") {
        if (!temporal_calvalue(arg(base, argc, 1))) return U
        return temporal_mkzdt(TpSec[self], TpNs[self], tz, 0)
    }
    if (mem == "add" || mem == "subtract") {
        o = temporal_todur(arg(base, argc, 1)); if (EX) return U
        rec = temporal_durrec(o)
        if (mem == "subtract") rec = temporal_durneg(rec)
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        ov = temporal_overflow(opts); if (EX) return U
        split(rec, a, " ")
        temporal_tdfrom(a[5], a[6], a[7], a[8], a[9], a[10])
        if (!temporal_zdtadd(TpSec[self], TpNs[self], tz, a[1], a[2], a[3], a[4], TdS, TdN, ov)) return U
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "until" || mem == "since") {
        o = temporal_tozdt(arg(base, argc, 1)); if (EX) return U
        opts = temporal_optobj(arg(base, argc, 2)); if (EX) return U
        if (!temporal_diffsettings(mem, opts, "datetime", " ", "nanosecond", "hour")) return U
        if (TpRank[TgLargest] <= 5) {
            temporal_tdsub(TpSec[o], TpNs[o], TpSec[self], TpNs[self])
            temporal_roundtd(TdS, TdN, TgInc, TgSmallest, TgMode)
            r = temporal_tdtodur(TdS, TdN, TgLargest)
        } else {
            if (!temporal_tzeq(tz, TpTz[o])) return fail("RangeError", "time zones must match")
            if (temporal_tdcmp(TpSec[self], TpNs[self], TpSec[o], TpNs[o]) == 0) return temporal_mkdur("0 0 0 0 0 0 0 0 0 0", 0)
            r = temporal_diffzdt(TpSec[self], TpNs[self], TpSec[o], TpNs[o], tz, TgLargest)
            if (EX || r == "") return U
            if (!(TgSmallest == "nanosecond" && TgInc == 1)) {
                temporal_dtfromep(TpSec[self], TpNs[self], temporal_tzoff(tz, TpSec[self], TpNs[self]))
                temporal_origin(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, tz)
                r = temporal_rrd(r, TpSec[o], TpNs[o], TgLargest, TgInc, TgSmallest, TgMode)
                if (EX || r == "") return U
            }
            r = temporal_idur2dur(r, TgLargest)
        }
        if (mem == "since") r = temporal_durneg(r)
        return temporal_mkdur(r, 0)
    }
    if (mem == "round") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "round requires options")
        opts = temporal_optparam(v, "smallestUnit"); if (EX) return U
        inc = temporal_roundinc(opts); if (EX) return U
        mode = temporal_roundmode(opts, "halfExpand"); if (EX) return U
        su = temporal_unitopt(opts, "smallestUnit", "!"); if (EX) return U
        if (su != "day") { if (!temporal_unitcheck(su, "time", 0)) return U }
        if (su == "day") { if (!temporal_valinc(inc, 1, 1)) return U }
        else if (!temporal_valinc(inc, temporal_maxdiv(su), 0)) return U
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        y = TqY; mo = TqMo; d = TqD; h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
        if (su == "day") {
            if (!temporal_startofday(tz, y, mo, d)) return U
            ssec = TqSec; sns = TqNs
            temporal_fromdays(date_days(y, mo, d) + 1)
            if (!temporal_startofday(tz, TqY, TqMo, TqD)) return U
            tsec = TqSec; tns = TqNs
            temporal_tdsub(tsec, tns, ssec, sns); ds = TdS; dn = TdN
            if (ds == 0 && dn == 0) return fail("RangeError", "empty day")
            temporal_tdsub(TpSec[self], TpNs[self], ssec, sns); es = TdS; en = TdN
            c = temporal_cmp2(2 * es - ds, 2 * en - dn)
            x = temporal_roundq(0, c, (es != 0 || en != 0), 0, mode)
            if (x) return temporal_mkzdt(tsec, tns, tz, 0)
            return temporal_mkzdt(ssec, sns, tz, 0)
        }
        tod = temporal_roundtod(temporal_tod(h, mi, s, ml, mc, na), su, inc, mode)
        c = TqCarry
        temporal_todsplit(tod)
        h = TqH; mi = TqMi; s = TqS; ml = TqMl; mc = TqMc; na = TqNa
        if (c) { temporal_fromdays(date_days(y, mo, d) + 1); y = TqY; mo = TqMo; d = TqD }
        if (!temporal_interp(y, mo, d, h, mi, s, ml, mc, na, "option", off, tz, "compatible", "prefer", 0, 0)) return U
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "equals") {
        o = temporal_tozdt(arg(base, argc, 1)); if (EX) return U
        return bool(temporal_tdcmp(TpSec[self], TpNs[self], TpSec[o], TpNs[o]) == 0 && temporal_tzeq(tz, TpTz[o]))
    }
    if (mem == "startOfDay") {
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        if (!temporal_startofday(tz, TqY, TqMo, TqD)) return U
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "getTimeZoneTransition") {
        v = arg(base, argc, 1)
        if (v == U) return fail("TypeError", "direction is required")
        opts = temporal_optparam(v, "direction"); if (EX) return U
        v = temporal_opt(opts, "direction"); if (EX) return U
        if (v == U) return fail("RangeError", "direction is required")
        c = text(tostr(v)); if (EX) return U
        if (c != "next" && c != "previous") return fail("RangeError", "invalid direction")
        if (!temporal_transition(tz, TpSec[self], TpNs[self], c == "next" ? 1 : -1)) { if (EX) return U; return NIL }
        return temporal_mkzdt(TqSec, TqNs, tz, 0)
    }
    if (mem == "toInstant") return temporal_mkinst(TpSec[self], TpNs[self], 0)
    if (mem == "toString") {
        opts = temporal_optobj(arg(base, argc, 1)); if (EX) return U
        c = temporal_calshow(opts); if (EX) return U
        if (!temporal_tsopts(opts, "zoned")) return U
        r = temporal_zstr(self, c, TqShowOff, TqShowTz, TqPrec, TqPUnit, TqPInc, TqPMode)
        if (EX) return U
        return str(r)
    }
    if (mem == "toLocaleString" || mem == "toJSON") return str(temporal_zstr(self, "auto", "auto", "auto", "auto", "nanosecond", 1, "trunc"))
    if (mem == "valueOf") return temporal_valueof()
    if (mem == "toPlainDate" || mem == "toPlainTime" || mem == "toPlainDateTime") {
        off = temporal_tzoff(tz, TpSec[self], TpNs[self]); if (EX) return U
        temporal_dtfromep(TpSec[self], TpNs[self], off)
        if (mem == "toPlainDate") return temporal_mkdate(TqY, TqMo, TqD, 0)
        if (mem == "toPlainTime") return temporal_mktime(TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
        return temporal_mkdt(TqY, TqMo, TqD, TqH, TqMi, TqS, TqMl, TqMc, TqNa, 0)
    }
    return 0
}
