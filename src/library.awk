# library.awk: Math, JSON, Number statics/prototype, parseFloat/parseInt,
# isNaN/isFinite, URI coding functions and the legacy escape/unescape.
#
# Entry points: lib_init() (per realm), lib_call(name,self,argc,base,nt) and
# lib_parse(stringId) (JSON text -> value, used for JSON modules).
# Numeric formatting cores (num_fixed, num_exp, num_prec, num_radix, ...) live
# in number.awk.  All private state is prefixed lib_.

function lib_boot(   i, c, h, s, n, k) {
    if (lib_ready) return
    lib_ready = 1
    lib_max = 1.7976931348623157e308
    lib_LN2 = 0.6931471805599453
    lib_LN10 = 2.302585092994046
    for (i = 1; i < 127; i++) {
        c = sprintf("%c", i); h = sprintf("%04x", i)
        lib_A2H[c] = h; lib_H2A[h] = c
    }
    for (i = 0; i < 16; i++) {
        c = substr("0123456789abcdef", i + 1, 1)
        lib_HV[c] = i; lib_HV[toupper(c)] = i
    }
    lib_Kempty = str(""); lib_Klength = str("length"); lib_Ktojson = str("toJSON")
    lib_Kraw = str("rawJSON"); lib_Ksource = str("source")
    lib_Hnull = lib_hx("null"); lib_Htrue = lib_hx("true"); lib_Hfalse = lib_hx("false")
    lib_Hcomma = lib_hx(","); lib_Hcolon = lib_hx(":"); lib_Hspace = lib_hx(" ")
    lib_Hlb = lib_hx("{"); lib_Hrb = lib_hx("}"); lib_Hls = lib_hx("["); lib_Hrs = lib_hx("]")
    lib_Hnl = lib_hx("\n"); lib_Hquote = lib_hx("\"")
    for (i = 0; i < 32; i++) lib_QE[sprintf("%04x", i)] = lib_hx("\\u00" sprintf("%02x", i))
    lib_QE["0008"] = lib_hx("\\b"); lib_QE["0009"] = lib_hx("\\t"); lib_QE["000a"] = lib_hx("\\n")
    lib_QE["000c"] = lib_hx("\\f"); lib_QE["000d"] = lib_hx("\\r")
    lib_QE["0022"] = lib_hx("\\\""); lib_QE["005c"] = lib_hx("\\\\")
    lib_UE["0022"] = "0022"; lib_UE["005c"] = "005c"; lib_UE["002f"] = "002f"
    lib_UE["0062"] = "0008"; lib_UE["0066"] = "000c"; lib_UE["006e"] = "000a"
    lib_UE["0072"] = "000d"; lib_UE["0074"] = "0009"
    s = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
    for (i = 1; i <= length(s); i++) lib_ALN[lib_A2H[substr(s, i, 1)]] = 1
    s = "-_.!~*'()"
    for (i = 1; i <= length(s); i++) lib_UNR[lib_A2H[substr(s, i, 1)]] = 1
    s = ";/?:@&=+$,"
    for (i = 1; i <= length(s); i++) lib_RES[lib_A2H[substr(s, i, 1)]] = 1
    s = "@*_+-./"
    for (i = 1; i <= length(s); i++) lib_ESU[lib_A2H[substr(s, i, 1)]] = 1
    lib_inf = lib_max * 10
}

# ASCII text -> hex UTF-16 units.
function lib_hx(s,   i, r) {
    for (i = 1; i <= length(s); i++) r = r lib_A2H[substr(s, i, 1)]
    return r
}

# Numeric value of a 4-hex-digit unit.
function lib_cu(u) {
    return ((lib_HV[substr(u, 1, 1)] * 16 + lib_HV[substr(u, 2, 1)]) * 16 + lib_HV[substr(u, 3, 1)]) * 16 + lib_HV[substr(u, 4, 1)]
}

# Value 0..15 of the hex digit that unit u encodes, or -1.
function lib_hexdig(u,   c) {
    if (!(u in lib_H2A)) return -1
    c = lib_H2A[u]
    if (!(c in lib_HV)) return -1
    return lib_HV[c]
}

function lib_err() { return EX || FAULT }

# ToIntegerOrInfinity of a Number id; infinities become +-1e300.
function lib_toint(a,   x) {
    if (a == NAN) return 0
    x = N[a]
    if (x > lib_max) return 1e300
    if (x < -lib_max) return -1e300
    return int(x) + 0
}

# ToLength of a value (may run user code).
function lib_tolength(v,   a, x) {
    a = tonum(v)
    if (lib_err()) return 0
    if (a == NAN) return 0
    x = N[a]
    if (x <= 0) return 0
    if (x > 9007199254740991) return 9007199254740991
    return int(x)
}

# ToUint32 of a Number id.
function lib_u32(a) {
    return a == NAN ? 0 : v_touint32(N[a])
}

# floor(log2(a)) for finite a > 0.
function lib_ilog2(a,   e) {
    e = int(log(a) / lib_LN2)
    while (v_p2(e) > a) e--
    while (v_p2(e + 1) <= a) e++
    return e
}

# log(1+x) without cancellation (x > -1).
function lib_log1p(x,   u) {
    if (x < 0.001 && x > -0.001) return x - x * x * (0.5 - x * (1 / 3 - x * (0.25 - x * (0.2 - x * (1 / 6 - x / 7)))))
    u = 1 + x
    return log(u) * (x / (u - 1))
}

# expm1(x) for -745 < x < 709.8.
function lib_expm1(x,   u) {
    u = exp(x)
    if (u == 1) return x
    if (u - 1 == -1) return -1
    return (u - 1) * x / log(u)
}

# Round |x| to a binary format with mb mantissa bits, minimum exponent emin
# and maximum exponent emax (ties to even); x finite and nonzero.
function lib_rbits(x, mb, emin, emax,   a, e, q, r, f, d, neg) {
    neg = x < 0
    a = neg ? -x : x
    e = lib_ilog2(a)
    if (e < emin) e = emin
    q = v_p2(e - mb + 1)
    r = a / q
    f = int(r)
    d = r - f
    if (d > 0.5 || (d == 0.5 && f % 2 == 1)) f++
    a = f * q
    if (a >= v_p2(emax + 1)) a = lib_inf
    return neg ? -a : a
}

# Exact cube root of finite t > 0.
function lib_cbrt(t,   c, s, i) {
    s = 1
    if (t > 1e100) { t = t * v_p2(-300); s = v_p2(100) }
    else if (t < 1e-100) { t = t * v_p2(300); s = v_p2(-100) }
    c = exp(log(t) / 3)
    for (i = 0; i < 3; i++) c = c - (c * c * c - t) / (3 * c * c)
    i = int(c + 0.5)
    if (i * i * i == t) c = i
    return c * s
}

function lib_log10(x,   r, rr, l) {
    l = log(x)
    r = l * 0.4342944819032518 + l * 1.0983196502167651e-17
    rr = int(r + (r < 0 ? -0.5 : 0.5))
    if (rr - r < 1e-9 && r - rr < 1e-9 && rr >= -300 && rr <= 308 && (("1e" rr) + 0) == x) return rr
    return r
}

function lib_log2(x,   e) {
    e = lib_ilog2(x)
    if (v_p2(e) == x) return e
    e = log(x)
    return e * 1.4426950408889634 + e * 2.0355273740931033e-17
}

# ---------------------------------------------------------------- Math

# Math.random has its own Park-Miller state; the clock's srand() use cannot
# perturb it.
function math_random_init(    a, b) {
    a = host_request("NOW") + 0
    b = host_request("MONO") + 0
    MathRandA = a % 2147483647
    if (MathRandA <= 0) MathRandA = 123456789
    MathRandB = b % 2147483647
    if (MathRandB <= 0) MathRandB = 987654321
    if (MathRandA == MathRandB) MathRandB = (MathRandB % 2147483646) + 1
    MathRandSeeded = 1
}
function math_random(    a, b) {
    if (!MathRandSeeded) math_random_init()
    MathRandA = (MathRandA * 48271) % 2147483647
    MathRandB = (MathRandB * 48271) % 2147483647
    a = MathRandA - 1
    b = MathRandB - 1
    return (a + b / 2147483647) / 2147483647
}

function lib_math(nm, base, argc,   a, b, x, y, t, r, i, n, best, nan) {
    nm = substr(nm, 6)
    if (nm == "max" || nm == "min") {
        best = (nm == "max") ? NINF : PINF
        nan = 0
        for (i = 1; i <= argc; i++) {
            n = tonum(S[base + i])
            if (lib_err()) return U
            if (n == NAN) { nan = 1; continue }
            x = N[n]
            if (nm == "max") {
                if (x > N[best] || (x == 0 && N[best] == 0 && best == NZERO)) best = n
            } else if (x < N[best] || (x == 0 && N[best] == 0 && n == NZERO)) best = n
        }
        return nan ? NAN : best
    }
    if (nm == "hypot") return lib_hypot(base, argc)
    if (nm == "random") return num(math_random())
    if (nm == "sumPrecise") return lib_sumprecise(arg(base, argc, 1))
    a = tonum(arg(base, argc, 1))
    if (lib_err()) return U
    if (nm == "atan2" || nm == "pow" || nm == "imul") {
        b = tonum(arg(base, argc, 2))
        if (lib_err()) return U
        if (nm == "pow") return binary("**", a, b)
        if (nm == "imul") return num(lib_imul(lib_u32(a), lib_u32(b)))
        if (a == NAN || b == NAN) return NAN
        return num(atan2(N[a], N[b]))
    }
    if (nm == "clz32") {
        x = lib_u32(a)
        if (x == 0) return num(32)
        n = 0
        while (x < 2147483648) { x *= 2; n++ }
        return num(n)
    }
    if (a == NAN) return NAN
    x = N[a]
    if (nm == "abs") return x == 0 ? num(0) : (x < 0 ? num(-x) : a)
    if (nm == "floor" || nm == "ceil" || nm == "trunc" || nm == "round") return lib_round(nm, a, x)
    if (nm == "sign") return x == 0 ? a : (x > 0 ? num(1) : num(-1))
    if (nm == "sqrt") return x < 0 ? NAN : (x == 0 ? a : num(sqrt(x)))
    if (nm == "fround") return (x == 0 || x > lib_max || x < -lib_max) ? a : num(lib_rbits(x, 24, -126, 127))
    if (nm == "f16round") return (x == 0 || x > lib_max || x < -lib_max) ? a : num(lib_rbits(x, 11, -14, 15))
    if (nm == "sin" || nm == "cos" || nm == "tan") {
        if (x > lib_max || x < -lib_max) return NAN
        if (nm == "cos") return num(cos(x))
        if (x == 0) return a
        return num(nm == "sin" ? sin(x) : sin(x) / cos(x))
    }
    if (nm == "exp") {
        if (x > lib_max) return a
        if (x < -lib_max) return num(0)
        if (x > 709.782712893384) return PINF
        if (x < -745.2) return num(0)
        if (x < -700) return num(exp(x + 100) * exp(-100))
        return num(exp(x))
    }
    if (nm == "expm1") {
        if (x == 0 || x > lib_max) return a
        if (x < -lib_max || x < -40) return num(-1)
        if (x > 709.782712893384) return PINF
        return num(lib_expm1(x))
    }
    if (nm == "log" || nm == "log1p" || nm == "log2" || nm == "log10") {
        t = (nm == "log1p") ? -1 : 0
        if (x < t) return NAN
        if (x == t) return NINF
        if (x > lib_max) return a
        if (nm == "log1p") return x == 0 ? a : num(lib_log1p(x))
        if (x == 1) return num(0)
        if (nm == "log") return num(log(x))
        return num(nm == "log2" ? lib_log2(x) : lib_log10(x))
    }
    if (nm == "acos" || nm == "asin") {
        if (x > 1 || x < -1) return NAN
        if (nm == "asin" && x == 0) return a
        r = sqrt((1 - x) * (1 + x))
        return num(nm == "acos" ? atan2(r, x) : atan2(x, r))
    }
    if (nm == "atan") return x == 0 ? a : num(atan2(x, 1))
    if (nm == "cbrt") {
        if (x == 0 || x > lib_max || x < -lib_max) return a
        return num(x < 0 ? -lib_cbrt(-x) : lib_cbrt(x))
    }
    if (nm == "sinh" || nm == "cosh" || nm == "tanh") return lib_hyp(nm, a, x)
    if (nm == "asinh") {
        if (x == 0 || x > lib_max || x < -lib_max) return a
        t = x < 0 ? -x : x
        if (t < 3.725290298461914e-9) return a
        if (t > 268435456) r = log(t) + lib_LN2
        else r = lib_log1p(t + t * t / (1 + sqrt(1 + t * t)))
        return num(x < 0 ? -r : r)
    }
    if (nm == "acosh") {
        if (x < 1) return NAN
        if (x == 1) return num(0)
        if (x > lib_max) return a
        if (x > 268435456) return num(log(x) + lib_LN2)
        return num(lib_log1p((x - 1) + sqrt((x - 1) * (x + 1))))
    }
    if (nm == "atanh") {
        if (x > 1 || x < -1) return NAN
        if (x == 1) return PINF
        if (x == -1) return NINF
        if (x == 0) return a
        t = x < 0 ? -x : x
        r = 0.5 * lib_log1p(2 * t / (1 - t))
        return num(x < 0 ? -r : r)
    }
    return unsupported("Math." nm)
}

function lib_round(nm, a, x,   t, f, d) {
    if (x == 0 || x > lib_max || x < -lib_max || x >= 4503599627370496 || x <= -4503599627370496) return a
    if (nm == "round") {
        f = int(x)
        if (f > x) f--
        d = x - f
        if (d >= 0.5) f++
        t = f
    } else {
        t = int(x)
        if (nm == "floor") { if (t > x) t-- }
        else if (nm == "ceil") { if (t < x) t++ }
    }
    if (t == 0 && x < 0) return NZERO
    return num(t)
}

function lib_hyp(nm, a, x,   t, e, r) {
    if (x == 0) return nm == "cosh" ? num(1) : a
    if (nm == "tanh") {
        if (x > lib_max) return num(1)
        if (x < -lib_max) return num(-1)
    } else if (x > lib_max || x < -lib_max) return nm == "cosh" ? PINF : a
    t = x < 0 ? -x : x
    if (nm == "tanh") {
        if (t > 22) return num(x < 0 ? -1 : 1)
        e = lib_expm1(2 * t)
        r = e / (e + 2)
    } else if (t > 710.4758600739439) {
        return (nm == "cosh" || x > 0) ? PINF : NINF
    } else if (nm == "sinh") {
        if (t < 0.0001) r = t * (1 + t * t / 6)
        else if (t < 1) { e = lib_expm1(t); r = (e + e / (e + 1)) / 2 }
        else if (t < 22) r = (exp(t) - exp(-t)) / 2
        else { e = exp(t / 2); r = (e / 2) * e }
    } else if (t <= 709) {
        e = exp(t)
        r = (e + 1 / e) / 2
    } else {
        e = exp(t / 2)
        r = (e / 2) * e
    }
    return num(nm != "cosh" && x < 0 ? -r : r)
}

function lib_imul(x, y,   xh, xl, r) {
    xh = int(x / 65536)
    xl = x % 65536
    r = (((xh * y) % 65536) * 65536 + xl * y) % 4294967296
    if (r == 0) return 0
    return r >= 2147483648 ? r - 4294967296 : r
}

function lib_hypot(base, argc,   i, n, x, nan, inf, mx, s, sum) {
    for (i = 1; i <= argc; i++) {
        n = tonum(S[base + i])
        if (lib_err()) return U
        lib_HY[i] = (n == NAN) ? "nan" : N[n]
    }
    for (i = 1; i <= argc; i++) {
        x = lib_HY[i]
        if (x == "nan") nan = 1
        else if (x > lib_max || x < -lib_max) inf = 1
        else {
            if (x < 0) x = -x
            lib_HY[i] = x
            if (x > mx) mx = x
        }
    }
    if (inf) return PINF
    if (nan) return NAN
    if (mx == 0) return num(0)
    s = (mx < 1e-100 || mx > 1e100) ? mx : 1
    for (i = 1; i <= argc; i++) { x = lib_HY[i] / s; sum += x * x }
    return num(sqrt(sum) * s)
}

# Limb arrays (A[0] = count, base 1e7, little endian) for exact summation.
function lib_bfrom(A, s,   n, i, e) {
    split("", A)
    n = 0
    e = length(s)
    while (e > 0) {
        i = e > 7 ? e - 6 : 1
        A[++n] = substr(s, i, e - i + 1) + 0
        e = i - 1
    }
    while (n > 1 && A[n] == 0) n--
    A[0] = n
}
function lib_badd(A, B,   n, i, c, t) {
    n = A[0] > B[0] ? A[0] : B[0]
    c = 0
    for (i = 1; i <= n; i++) {
        t = A[i] + B[i] + c
        if (t >= 10000000) { t -= 10000000; c = 1 } else c = 0
        A[i] = t
    }
    if (c) A[++n] = 1
    A[0] = n
}
function lib_bcmp(A, B,   i) {
    if (A[0] != B[0]) return A[0] < B[0] ? -1 : 1
    for (i = A[0]; i >= 1; i--) if (A[i] != B[i]) return A[i] < B[i] ? -1 : 1
    return 0
}
# A -= B for A >= B.
function lib_bsub(A, B,   n, i, c, t) {
    n = A[0]
    c = 0
    for (i = 1; i <= n; i++) {
        t = A[i] - B[i] - c
        if (t < 0) { t += 10000000; c = 1 } else c = 0
        A[i] = t
    }
    while (n > 1 && A[n] == 0) n--
    A[0] = n
}
function lib_btext(A,   i, s) {
    s = sprintf("%d", A[A[0]])
    for (i = A[0] - 1; i >= 1; i--) s = s sprintf("%07d", A[i])
    return s
}

# Math.sumPrecise(items): exact sum of finite doubles in decimal fixed point
# (10^-1074 units), rounded once by the string-to-double conversion.
function lib_sumprecise(items,   it, v, x, st, d, e, i, s, neg, pos, sign, cnt, tx) {
    it = iter_open(items)
    if (lib_err()) return U
    st = "minus-zero"
    lib_bfrom(lib_SP, "0"); lib_bfrom(lib_SN, "0")
    while (1) {
        v = iter_step(it)
        if (!v) {
            if (lib_err()) return U
            break
        }
        if (T[v] != "number") {
            it_close_quiet(it)
            return fail("TypeError", "Math.sumPrecise: value is not a Number")
        }
        if (st == "nan") continue
        x = N[v]
        if (v == NAN) st = "nan"
        else if (v == PINF) st = (st == "minus-inf") ? "nan" : "plus-inf"
        else if (v == NINF) st = (st == "plus-inf") ? "nan" : "minus-inf"
        else if (v != NZERO && (st == "minus-zero" || st == "finite")) {
            st = "finite"
            if (x == 0) continue
            neg = x < 0
            d = v_exact(neg ? -x : x)
            e = v_e10 - length(d) + 1 + 1074
            lib_bfrom(lib_SB, d v_rep("0", e))
            if (neg) lib_badd(lib_SN, lib_SB)
            else lib_badd(lib_SP, lib_SB)
        }
    }
    if (st == "nan") return NAN
    if (st == "plus-inf") return PINF
    if (st == "minus-inf") return NINF
    if (st == "minus-zero") return NZERO
    sign = lib_bcmp(lib_SP, lib_SN)
    if (sign == 0) return num(0)
    if (sign > 0) { lib_bsub(lib_SP, lib_SN); s = lib_btext(lib_SP) }
    else { lib_bsub(lib_SN, lib_SP); s = lib_btext(lib_SN) }
    if (length(s) < 1075) s = v_rep("0", 1075 - length(s)) s
    tx = substr(s, 1, length(s) - 1074) "." substr(s, length(s) - 1073)
    x = tx + 0
    return num(sign < 0 ? -x : x)
}

# ---------------------------------------------------------------- Number

function lib_thisnum(self,   v) {
    if (T[self] == "number") return self
    if (isobj(self) && (self in Box) && T[Box[self]] == "number") return Box[self]
    return fail("TypeError", "Number.prototype method called on incompatible receiver")
}

function lib_number(nm, self, argc, base,   v, a, x, f, r, fin) {
    nm = substr(nm, 8)
    v = arg(base, argc, 1)
    if (nm == "isFinite" || nm == "isNaN" || nm == "isInteger" || nm == "isSafeInteger") {
        if (T[v] != "number") return FALSE
        x = N[v]
        if (nm == "isNaN") return bool(v == NAN)
        if (v == NAN || x > lib_max || x < -lib_max) return FALSE
        if (nm == "isFinite") return TRUE
        if (x != int(x)) return FALSE
        if (nm == "isInteger") return TRUE
        return bool(x <= 9007199254740991 && x >= -9007199254740991)
    }
    a = lib_thisnum(self)
    if (lib_err()) return U
    x = N[a]
    fin = (a != NAN && x <= lib_max && x >= -lib_max)
    if (nm == "toString") {
        r = 10
        if (v != U) {
            r = tonum(v)
            if (lib_err()) return U
            r = lib_toint(r)
        }
        if (r < 2 || r > 36) return fail("RangeError", "toString() radix must be between 2 and 36")
        if (r == 10) return tostr(a)
        return str(num_radix(x, r))
    }
    if (nm == "toLocaleString") return tostr(a)
    if (nm == "toPrecision" && v == U) return tostr(a)
    f = tonum(v)
    if (lib_err()) return U
    f = lib_toint(f)
    if (nm == "toFixed") {
        if (f < 0 || f > 100) return fail("RangeError", "toFixed() digits argument must be between 0 and 100")
        if (!fin || x >= 1e21 || x <= -1e21) return tostr(a)
        return str(num_fixed(x, f))
    }
    if (nm == "toExponential") {
        if (!fin) return tostr(a)
        if (f < 0 || f > 100) return fail("RangeError", "toExponential() argument must be between 0 and 100")
        return str(num_exp(x, v == U ? -1 : f))
    }
    if (nm == "toPrecision") {
        if (!fin) return tostr(a)
        if (f < 1 || f > 100) return fail("RangeError", "toPrecision() argument must be between 1 and 100")
        return str(num_prec(x, f))
    }
    return unsupported("Number." nm)
}

function lib_parsefloat(v,   s, raw, p) {
    s = tostr(v)
    if (lib_err()) return U
    raw = utf8(str_hex(str_trim(s, "start")))
    p = num_decprefix(raw)
    if (!p) return NAN
    return num_parse(substr(raw, 1, p))
}

function lib_parseint(v, rv,   s, raw, n, radix, sign, strip, i, d, x) {
    s = tostr(v)
    if (lib_err()) return U
    raw = utf8(str_hex(str_trim(s, "start")))
    rv = tonum(rv)
    if (lib_err()) return U
    radix = (rv == NAN) ? 0 : v_toint32(N[rv])
    sign = 1
    d = substr(raw, 1, 1)
    if (d == "-") { sign = -1; raw = substr(raw, 2) }
    else if (d == "+") raw = substr(raw, 2)
    strip = 1
    if (radix != 0) {
        if (radix < 2 || radix > 36) return NAN
        if (radix != 16) strip = 0
    } else radix = 10
    if (strip && (substr(raw, 1, 2) == "0x" || substr(raw, 1, 2) == "0X")) { raw = substr(raw, 3); radix = 16 }
    n = length(raw)
    i = 0
    while (i < n) {
        d = v_digval(substr(raw, i + 1, 1))
        if (d < 0 || d >= radix) break
        i++
    }
    if (i == 0) return NAN
    x = num_radixval(substr(raw, 1, i), radix)
    return num(sign < 0 ? -x : x)
}

# ---------------------------------------------------------------- URI coding

# Encode: full=1 keeps URI reserved characters and '#'.
function lib_encode(h, full,   n, i, u, c, c2, cp, o, nb, b1, b2, b3, b4) {
    n = length(h) / 4
    for (i = 0; i < n; i++) {
        u = substr(h, 4 * i + 1, 4)
        if (u in lib_ALN || u in lib_UNR || (full && (u in lib_RES || u == "0023"))) { o = o lib_H2A[u]; continue }
        c = lib_cu(u)
        if (c >= 56320 && c < 57344) return fail("URIError", "URI malformed")
        cp = c
        if (c >= 55296 && c < 56320) {
            if (i + 1 >= n) return fail("URIError", "URI malformed")
            c2 = lib_cu(substr(h, 4 * i + 5, 4))
            if (c2 < 56320 || c2 >= 57344) return fail("URIError", "URI malformed")
            cp = 65536 + (c - 55296) * 1024 + (c2 - 56320)
            i++
        }
        if (cp < 128) o = o sprintf("%%%02X", cp)
        else if (cp < 2048) o = o sprintf("%%%02X%%%02X", 192 + int(cp / 64), 128 + cp % 64)
        else if (cp < 65536) o = o sprintf("%%%02X%%%02X%%%02X", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
        else o = o sprintf("%%%02X%%%02X%%%02X%%%02X", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
    }
    return str(o)
}

# Octet encoded by "%XX" at unit index i, or -1.
function lib_octet(h, i, n,   hi, lo) {
    if (i + 2 >= n) return -1
    if (substr(h, 4 * i + 1, 4) != "0025") return -1
    hi = lib_hexdig(substr(h, 4 * i + 5, 4))
    lo = lib_hexdig(substr(h, 4 * i + 9, 4))
    if (hi < 0 || lo < 0) return -1
    return hi * 16 + lo
}

# Decode: full=1 preserves escapes of reserved characters and '#'.
function lib_decode(h, full,   n, i, u, b, k, cnt, j, o, cp, b2, lo, hi, ch, raw) {
    n = length(h) / 4
    for (i = 0; i < n; i++) {
        u = substr(h, 4 * i + 1, 4)
        if (u != "0025") { o = o u; continue }
        b = lib_octet(h, i, n)
        if (b < 0) return fail("URIError", "URI malformed")
        if (b < 128) {
            ch = sprintf("%04x", b)
            if (full && (ch in lib_RES || ch == "0023")) o = o substr(h, 4 * i + 1, 12)
            else o = o ch
            i += 2
            continue
        }
        if (b < 192 || b >= 248) return fail("URIError", "URI malformed")
        cnt = b < 224 ? 2 : (b < 240 ? 3 : 4)
        cp = b - (cnt == 2 ? 192 : (cnt == 3 ? 224 : 240))
        for (j = 1; j < cnt; j++) {
            b2 = lib_octet(h, i + 3 * j, n)
            if (b2 < 128 || b2 >= 192) return fail("URIError", "URI malformed")
            cp = cp * 64 + b2 - 128
        }
        if ((cnt == 2 && cp < 128) || (cnt == 3 && (cp < 2048 || (cp >= 55296 && cp < 57344))) || (cnt == 4 && (cp < 65536 || cp > 1114111)))
            return fail("URIError", "URI malformed")
        i += 3 * cnt - 1
        if (cp < 65536) o = o sprintf("%04x", cp)
        else {
            cp -= 65536
            o = o sprintf("%04x%04x", 55296 + int(cp / 1024), 56320 + cp % 1024)
        }
    }
    return str16(o)
}

function lib_escape(h,   n, i, u, c, o) {
    n = length(h) / 4
    for (i = 0; i < n; i++) {
        u = substr(h, 4 * i + 1, 4)
        if (u in lib_ALN || u in lib_ESU) { o = o u; continue }
        c = lib_cu(u)
        if (c < 256) o = o lib_hx(sprintf("%%%02X", c))
        else o = o lib_hx(sprintf("%%u%04X", c))
    }
    return str16(o)
}

function lib_unescape(h,   n, i, u, o, k, v, j, d) {
    n = length(h) / 4
    for (i = 0; i < n; i++) {
        u = substr(h, 4 * i + 1, 4)
        if (u == "0025") {
            if (i + 6 <= n && substr(h, 4 * i + 5, 4) == "0075") {
                v = 0
                for (j = 0; j < 4; j++) {
                    d = lib_hexdig(substr(h, 4 * (i + 2 + j) + 1, 4))
                    if (d < 0) break
                    v = v * 16 + d
                }
                if (j == 4) { o = o sprintf("%04x", v); i += 5; continue }
            }
            if (i + 3 <= n) {
                d = lib_hexdig(substr(h, 4 * i + 5, 4))
                k = lib_hexdig(substr(h, 4 * i + 9, 4))
                if (d >= 0 && k >= 0) { o = o sprintf("%04x", d * 16 + k); i += 2; continue }
            }
        }
        o = o u
    }
    return str16(o)
}

# ---------------------------------------------------------------- JSON.parse

function lib_perr(msg) {
    if (lib_pi >= lib_pn) return fail("SyntaxError", "Unexpected end of JSON input")
    return fail("SyntaxError", msg " in JSON at position " lib_pi)
}

function lib_pws(   u) {
    while (lib_pi < lib_pn) {
        u = substr(lib_ph, 4 * lib_pi + 1, 4)
        if (u != "0020" && u != "000a" && u != "000d" && u != "0009") return
        lib_pi++
    }
}

function lib_isdig(u) { return u >= "0030" && u <= "0039" }

# Parse a string token at lib_pi (opening quote); returns a string id.
function lib_pstring(   start, u, o, d, j, v) {
    lib_pi++
    start = lib_pi
    while (1) {
        if (lib_pi >= lib_pn) return lib_perr("Unterminated string")
        u = substr(lib_ph, 4 * lib_pi + 1, 4)
        if (u == "0022") break
        if (u < "0020") return lib_perr("Bad control character in string literal")
        if (u != "005c") { lib_pi++; continue }
        o = o substr(lib_ph, 4 * start + 1, 4 * (lib_pi - start))
        lib_pi++
        if (lib_pi >= lib_pn) return lib_perr("Bad escaped character")
        u = substr(lib_ph, 4 * lib_pi + 1, 4)
        if (u in lib_UE) o = o lib_UE[u]
        else if (u == "0075") {
            v = 0
            for (j = 1; j <= 4; j++) {
                d = lib_pi + j < lib_pn ? lib_hexdig(substr(lib_ph, 4 * (lib_pi + j) + 1, 4)) : -1
                if (d < 0) { lib_pi += j; return lib_perr("Bad Unicode escape") }
                v = v * 16 + d
            }
            o = o sprintf("%04x", v)
            lib_pi += 4
        } else return lib_perr("Bad escaped character")
        lib_pi++
        start = lib_pi
    }
    o = o substr(lib_ph, 4 * start + 1, 4 * (lib_pi - start))
    lib_pi++
    return str16(o)
}

# Parse one JSON value; with lib_pwant the parse record node is left in lib_pnode.
function lib_pvalue(   u, me, v, start, key, val, j, t4, ntx, k) {
    lib_pws()
    if (lib_pi >= lib_pn) return lib_perr("")
    start = lib_pi
    u = substr(lib_ph, 4 * lib_pi + 1, 4)
    if (lib_pwant) me = ++lib_pnn
    if (u == "007b") {
        lib_pi++
        v = obj(I[R, "Object.prototype"], "Object")
        lib_pws()
        if (substr(lib_ph, 4 * lib_pi + 1, 4) == "007d") lib_pi++
        else while (1) {
            lib_pws()
            if (substr(lib_ph, 4 * lib_pi + 1, 4) != "0022" || lib_pi >= lib_pn) return lib_perr("Expected property name")
            key = lib_pstring()
            if (lib_err()) return U
            lib_pws()
            if (substr(lib_ph, 4 * lib_pi + 1, 4) != "003a" || lib_pi >= lib_pn) return lib_perr("Expected ':'")
            lib_pi++
            val = lib_pvalue()
            if (lib_err()) return U
            if (lib_pwant) lib_PK[me, key] = lib_pnode
            define(v, key, val, "wec")
            lib_pws()
            u = lib_pi < lib_pn ? substr(lib_ph, 4 * lib_pi + 1, 4) : ""
            if (u == "002c") { lib_pi++; continue }
            if (u == "007d") { lib_pi++; break }
            return lib_perr("Expected ',' or '}'")
        }
        if (lib_pwant) lib_PV[me] = v
    } else if (u == "005b") {
        lib_pi++
        v = array()
        lib_pws()
        j = 0
        if (substr(lib_ph, 4 * lib_pi + 1, 4) == "005d") lib_pi++
        else while (1) {
            val = lib_pvalue()
            if (lib_err()) return U
            if (lib_pwant) lib_PE[me, ++j] = lib_pnode
            append(v, val)
            lib_pws()
            u = lib_pi < lib_pn ? substr(lib_ph, 4 * lib_pi + 1, 4) : ""
            if (u == "002c") { lib_pi++; continue }
            if (u == "005d") { lib_pi++; break }
            return lib_perr("Expected ',' or ']'")
        }
        if (lib_pwant) { lib_PV[me] = v; lib_PEN[me] = j }
    } else {
        if (u == "0022") v = lib_pstring()
        else if (u == "002d" || lib_isdig(u)) {
            j = lib_pi
            if (u == "002d") j++
            u = j < lib_pn ? substr(lib_ph, 4 * j + 1, 4) : ""
            if (!lib_isdig(u)) { lib_pi = j; return lib_perr("No number after minus sign") }
            if (u == "0030") j++
            else while (j < lib_pn && lib_isdig(substr(lib_ph, 4 * j + 1, 4))) j++
            if (j < lib_pn && substr(lib_ph, 4 * j + 1, 4) == "002e") {
                j++
                if (!(j < lib_pn && lib_isdig(substr(lib_ph, 4 * j + 1, 4)))) { lib_pi = j; return lib_perr("Unterminated fractional number") }
                while (j < lib_pn && lib_isdig(substr(lib_ph, 4 * j + 1, 4))) j++
            }
            u = j < lib_pn ? substr(lib_ph, 4 * j + 1, 4) : ""
            if (u == "0065" || u == "0045") {
                j++
                u = j < lib_pn ? substr(lib_ph, 4 * j + 1, 4) : ""
                if (u == "002b" || u == "002d") j++
                if (!(j < lib_pn && lib_isdig(substr(lib_ph, 4 * j + 1, 4)))) { lib_pi = j; return lib_perr("Exponent part is missing a number") }
                while (j < lib_pn && lib_isdig(substr(lib_ph, 4 * j + 1, 4))) j++
            }
            for (k = lib_pi; k < j; k++) ntx = ntx lib_H2A[substr(lib_ph, 4 * k + 1, 4)]
            lib_pi = j
            v = num_parse(ntx)
        } else {
            t4 = substr(lib_ph, 4 * lib_pi + 1, 16)
            if (t4 == lib_Htrue) v = TRUE
            else if (t4 == lib_Hnull) v = NIL
            else if (substr(lib_ph, 4 * lib_pi + 1, 20) == lib_Hfalse) { v = FALSE; lib_pi++ }
            else return lib_perr("Unexpected token")
            lib_pi += 4
        }
        if (lib_err()) return U
        if (lib_pwant) {
            lib_PV[me] = v
            lib_PS[me] = str16(substr(lib_ph, 4 * start + 1, 4 * (lib_pi - start)))
        }
    }
    lib_pnode = me
    return v
}

function lib_jparse(sid, reviver,   v, root, node) {
    lib_ph = str_hex(sid)
    lib_pn = length(lib_ph) / 4
    lib_pi = 0
    lib_pwant = reviver ? 1 : 0
    v = lib_pvalue()
    if (lib_err()) return U
    node = lib_pnode
    lib_pws()
    if (lib_pi < lib_pn) return lib_perr("Unexpected non-whitespace character after JSON data")
    if (!reviver) return v
    root = obj(I[R, "Object.prototype"], "Object")
    define(root, lib_Kempty, v, "wec")
    return lib_internal(root, lib_Kempty, reviver, node)
}

function lib_parse(sid) {
    lib_boot()
    return lib_jparse(sid, 0)
}

# InternalizeJSONProperty with parse records (node 0 = no record).
function lib_internal(holder, name, reviver, node,   val, ctx, rec, isarr, len, i, key, ch, nv, ks, n) {
    val = get(holder, name)
    if (lib_err()) return U
    ctx = obj(I[R, "Object.prototype"], "Object")
    rec = (node && same(lib_PV[node], val)) ? node : 0
    if (rec && !isobj(val)) define(ctx, lib_Ksource, lib_PS[rec], "wec")
    if (isobj(val)) {
        isarr = isarray(val)
        if (lib_err()) return U
        if (isarr) {
            len = lib_tolength(get(val, lib_Klength))
            if (lib_err()) return U
            for (i = 0; i < len; i++) {
                key = str(sprintf("%d", i))
                ch = (rec && i < lib_PEN[rec]) ? lib_PE[rec, i + 1] : 0
                nv = lib_internal(val, key, reviver, ch)
                if (lib_err()) return U
                if (nv == U) remove(val, key, 0)
                else define(val, key, nv, "wec")
                if (lib_err()) return U
            }
        } else {
            ks = keys(val, 1, 0)
            if (lib_err()) return U
            n = ALen[ks]
            for (i = 0; i < n; i++) {
                key = ob_el(ks, i)
                ch = (rec && ((rec, key) in lib_PK)) ? lib_PK[rec, key] : 0
                nv = lib_internal(val, key, reviver, ch)
                if (lib_err()) return U
                if (nv == U) remove(val, key, 0)
                else define(val, key, nv, "wec")
                if (lib_err()) return U
            }
        }
    }
    return invoke(reviver, holder, 3, name, val, ctx)
}

# ---------------------------------------------------------------- JSON.stringify

# QuoteJSONString on hex units; returns hex units.
function lib_quote(h,   n, i, u, o, start, rep) {
    n = length(h) / 4
    start = 0
    o = lib_Hquote
    for (i = 0; i < n; i++) {
        u = substr(h, 4 * i + 1, 4)
        rep = ""
        if (u < "0020" || u == "0022" || u == "005c") rep = lib_QE[u]
        else if (u >= "d800" && u <= "dfff") {
            if (u <= "dbff" && i + 1 < n && substr(h, 4 * i + 5, 4) >= "dc00" && substr(h, 4 * i + 5, 4) <= "dfff") { i++; continue }
            rep = lib_hx("\\u" u)
        } else continue
        o = o substr(h, 4 * start + 1, 4 * (i - start)) rep
        start = i + 1
    }
    return o substr(h, 4 * start + 1, 4 * (n - start)) lib_Hquote
}

# SerializeJSONProperty; returns hex text, "" for undefined.
function lib_sprop(c, key, holder, stack, indent,   value, tj, kd, t) {
    value = get(holder, key)
    if (lib_err()) return ""
    if (isobj(value) || T[value] == "bigint") {
        tj = get(value, lib_Ktojson)
        if (lib_err()) return ""
        if (T[tj] == "function") {
            value = invoke(tj, value, 1, key)
            if (lib_err()) return ""
        }
    }
    if (lib_RF[c]) {
        value = invoke(lib_RF[c], holder, 2, key, value)
        if (lib_err()) return ""
    }
    if (isobj(value)) {
        if (value in lib_RAW) return str_hex(get(value, lib_Kraw))
        kd = Kind[value]
        if (kd == "Number") value = tonum(value)
        else if (kd == "String") value = tostr(value)
        else if (kd == "Boolean" || kd == "BigInt") value = Box[value]
        if (lib_err()) return ""
    }
    if (value == NIL) return lib_Hnull
    if (value == TRUE) return lib_Htrue
    if (value == FALSE) return lib_Hfalse
    t = T[value]
    if (t == "string") return lib_quote(str_hex(value))
    if (t == "number") {
        if (value == NAN || N[value] > lib_max || N[value] < -lib_max) return lib_Hnull
        return str_hex(tostr(value))
    }
    if (t == "bigint") {
        fail("TypeError", "Do not know how to serialize a BigInt")
        return ""
    }
    if (t == "object") {
        if (isarray(value)) return lib_sarray(c, value, stack, indent)
        if (lib_err()) return ""
        return lib_sobj(c, value, stack, indent)
    }
    return ""
}

function lib_sobj(c, value, stack, indent,   gap, ind, ks, kn, i, key, sv, res, np, sep, pl) {
    if (index(stack, "|" value "|")) {
        fail("TypeError", "Converting circular structure to JSON")
        return ""
    }
    stack = stack "|" value "|"
    gap = lib_GAP[c]
    ind = indent gap
    pl = lib_HASPL[c]
    if (pl) kn = lib_PLn[c]
    else {
        ks = keys(value, 1, 0)
        if (lib_err()) return ""
        kn = ALen[ks]
    }
    sep = (gap == "") ? lib_Hcomma : lib_Hcomma lib_Hnl ind
    for (i = 1; i <= kn; i++) {
        key = pl ? lib_PL[c, i] : ob_el(ks, i - 1)
        sv = lib_sprop(c, key, value, stack, ind)
        if (lib_err()) return ""
        if (sv == "") continue
        res = res (np++ ? sep : "") lib_quote(str_hex(key)) lib_Hcolon (gap == "" ? "" : lib_Hspace) sv
    }
    if (!np) return lib_Hlb lib_Hrb
    if (gap == "") return lib_Hlb res lib_Hrb
    return lib_Hlb lib_Hnl ind res lib_Hnl indent lib_Hrb
}

function lib_sarray(c, value, stack, indent,   gap, ind, len, i, sv, res, sep) {
    if (index(stack, "|" value "|")) {
        fail("TypeError", "Converting circular structure to JSON")
        return ""
    }
    stack = stack "|" value "|"
    gap = lib_GAP[c]
    ind = indent gap
    len = lib_tolength(get(value, lib_Klength))
    if (lib_err()) return ""
    sep = (gap == "") ? lib_Hcomma : lib_Hcomma lib_Hnl ind
    for (i = 0; i < len; i++) {
        sv = lib_sprop(c, str(sprintf("%d", i)), value, stack, ind)
        if (lib_err()) return ""
        res = res (i ? sep : "") (sv == "" ? lib_Hnull : sv)
    }
    if (len == 0) return lib_Hls lib_Hrs
    if (gap == "") return lib_Hls res lib_Hrs
    return lib_Hls lib_Hnl ind res lib_Hnl indent lib_Hrs
}

function lib_stringify(base, argc,   v, rep, sp, c, n, i, item, p, w, wrapper, r) {
    v = arg(base, argc, 1); rep = arg(base, argc, 2); sp = arg(base, argc, 3)
    c = ++lib_nctx
    lib_RF[c] = 0; lib_HASPL[c] = 0; lib_PLn[c] = 0; lib_GAP[c] = ""
    if (isobj(rep)) {
        if (T[rep] == "function") lib_RF[c] = rep
        else {
            w = isarray(rep)
            if (lib_err()) return U
            if (w) {
                lib_HASPL[c] = 1
                n = lib_tolength(get(rep, lib_Klength))
                if (lib_err()) return U
                for (i = 0; i < n; i++) {
                    item = get(rep, str(sprintf("%d", i)))
                    if (lib_err()) return U
                    p = 0
                    if (T[item] == "string") p = item
                    else if (T[item] == "number") p = tostr(item)
                    else if (isobj(item) && (Kind[item] == "String" || Kind[item] == "Number")) p = tostr(item)
                    if (lib_err()) return U
                    if (p && !((c, p) in lib_PLset)) { lib_PLset[c, p] = 1; lib_PL[c, ++lib_PLn[c]] = p }
                }
            }
        }
    }
    if (isobj(sp)) {
        if (Kind[sp] == "Number") sp = tonum(sp)
        else if (Kind[sp] == "String") sp = tostr(sp)
        if (lib_err()) return U
    }
    if (T[sp] == "number") {
        n = lib_toint(sp)
        if (n > 10) n = 10
        for (i = 0; i < n; i++) lib_GAP[c] = lib_GAP[c] lib_Hspace
    } else if (T[sp] == "string") lib_GAP[c] = substr(str_hex(sp), 1, 40)
    wrapper = obj(I[R, "Object.prototype"], "Object")
    define(wrapper, lib_Kempty, v, "wec")
    r = lib_sprop(c, lib_Kempty, wrapper, "", "")
    if (lib_err() || r == "") return U
    return str16(r)
}

function lib_rawjson(v,   s, h, first, last, p) {
    s = tostr(v)
    if (lib_err()) return U
    h = str_hex(s)
    if (h == "") return fail("SyntaxError", "Invalid value for JSON.rawJSON")
    first = substr(h, 1, 4); last = substr(h, length(h) - 3, 4)
    if (first == "0009" || first == "000a" || first == "000d" || first == "0020" || last == "0009" || last == "000a" || last == "000d" || last == "0020")
        return fail("SyntaxError", "Invalid value for JSON.rawJSON")
    lib_ph = h; lib_pn = length(h) / 4; lib_pi = 0; lib_pwant = 0
    p = lib_pvalue()
    if (lib_err()) return U
    if (lib_pi < lib_pn) return lib_perr("Unexpected non-whitespace character after JSON data")
    if (isobj(p)) return fail("SyntaxError", "JSON.rawJSON cannot create objects or arrays")
    p = obj(NIL, "Object")
    define(p, lib_Kraw, s, "e")
    FrozenExt[p] = 1
    lib_RAW[p] = 1
    return p
}

# ---------------------------------------------------------------- install/dispatch

function lib_def(owner, name, arity, prefix,   f) {
    f = native(prefix "." name, name, arity)
    define(owner, str(name), f, "wc")
    return f
}

function lib_init(   m, j, o, n, names, i, k, f, nc, np, spec) {
    lib_boot()
    m = obj(I[R, "Object.prototype"], "Math")
    global("Math", m)
    define(m, W["toStringTag"], str("Math"), "c")
    n = split("E:2.718281828459045 LN10:2.302585092994046 LN2:0.6931471805599453 LOG10E:0.4342944819032518 LOG2E:1.4426950408889634 PI:3.141592653589793 SQRT1_2:0.7071067811865476 SQRT2:1.4142135623730951", names, " ")
    for (i = 1; i <= n; i++) {
        k = index(names[i], ":")
        define(m, str(substr(names[i], 1, k - 1)), num(substr(names[i], k + 1) + 0), "")
    }
    n = split("abs:1 acos:1 acosh:1 asin:1 asinh:1 atan:1 atan2:2 atanh:1 cbrt:1 ceil:1 clz32:1 cos:1 cosh:1 exp:1 expm1:1 f16round:1 floor:1 fround:1 hypot:2 imul:2 log:1 log10:1 log1p:1 log2:1 max:2 min:2 pow:2 random:0 round:1 sign:1 sin:1 sinh:1 sqrt:1 sumPrecise:1 tan:1 tanh:1 trunc:1", spec, " ")
    for (i = 1; i <= n; i++) {
        k = index(spec[i], ":")
        lib_def(m, substr(spec[i], 1, k - 1), substr(spec[i], k + 1) + 0, "Math")
    }
    j = obj(I[R, "Object.prototype"], "JSON")
    global("JSON", j)
    define(j, W["toStringTag"], str("JSON"), "c")
    lib_def(j, "parse", 2, "JSON"); lib_def(j, "stringify", 3, "JSON")
    lib_def(j, "rawJSON", 1, "JSON"); lib_def(j, "isRawJSON", 1, "JSON")

    nc = I[R, "Number"]; np = I[R, "Number.prototype"]
    define(nc, str("EPSILON"), num(v_p2(-52)), "")
    define(nc, str("MAX_SAFE_INTEGER"), num(9007199254740991), "")
    define(nc, str("MIN_SAFE_INTEGER"), num(-9007199254740991), "")
    define(nc, str("MAX_VALUE"), num(lib_max), "")
    define(nc, str("MIN_VALUE"), num(v_p2(-1074)), "")
    define(nc, str("NaN"), NAN, "")
    define(nc, str("NEGATIVE_INFINITY"), NINF, "")
    define(nc, str("POSITIVE_INFINITY"), PINF, "")
    lib_def(nc, "isFinite", 1, "Number"); lib_def(nc, "isInteger", 1, "Number")
    lib_def(nc, "isNaN", 1, "Number"); lib_def(nc, "isSafeInteger", 1, "Number")
    f = global("parseFloat", native("Global.parseFloat", "parseFloat", 1)); define(nc, str("parseFloat"), f, "wc")
    f = global("parseInt", native("Global.parseInt", "parseInt", 2)); define(nc, str("parseInt"), f, "wc")
    lib_def(np, "toString", 1, "Number"); lib_def(np, "toLocaleString", 0, "Number")
    lib_def(np, "toFixed", 1, "Number"); lib_def(np, "toExponential", 1, "Number")
    lib_def(np, "toPrecision", 1, "Number")

    n = split("isNaN isFinite encodeURI encodeURIComponent decodeURI decodeURIComponent escape unescape", names, " ")
    for (i = 1; i <= n; i++) global(names[i], native("Global." names[i], names[i], 1))
}

function lib_call(name, self, argc, base, nt,   p, a, v) {
    p = substr(name, 1, 5)
    if (p == "Math.") return lib_math(name, base, argc)
    if (p == "Numbe") {
        if (name ~ /^Number\.(isFinite|isInteger|isNaN|isSafeInteger|toString|toLocaleString|toFixed|toExponential|toPrecision)$/) return lib_number(name, self, argc, base)
        return 0
    }
    if (p == "JSON.") {
        a = substr(name, 6)
        v = arg(base, argc, 1)
        if (a == "parse") {
            v = tostr(v)
            if (lib_err()) return U
            a = arg(base, argc, 2)
            return lib_jparse(v, T[a] == "function" ? a : 0)
        }
        if (a == "stringify") return lib_stringify(base, argc)
        if (a == "rawJSON") return lib_rawjson(v)
        if (a == "isRawJSON") return bool(isobj(v) && (v in lib_RAW))
        return 0
    }
    if (p != "Globa") return 0
    a = substr(name, 8)
    v = arg(base, argc, 1)
    if (a == "parseFloat") return lib_parsefloat(v)
    if (a == "parseInt") return lib_parseint(v, arg(base, argc, 2))
    if (a == "isNaN" || a == "isFinite") {
        v = tonum(v)
        if (lib_err()) return U
        if (a == "isNaN") return bool(v == NAN)
        return bool(v != NAN && N[v] <= lib_max && N[v] >= -lib_max)
    }
    if (a == "escape" || a == "unescape" || a ~ /URI/) {
        v = tostr(v)
        if (lib_err()) return U
        if (a == "escape") return lib_escape(str_hex(v))
        if (a == "unescape") return lib_unescape(str_hex(v))
        if (a == "encodeURI") return lib_encode(str_hex(v), 1)
        if (a == "encodeURIComponent") return lib_encode(str_hex(v), 0)
        return lib_decode(str_hex(v), a == "decodeURI")
    }
    return 0
}
