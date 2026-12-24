# buffer.awk: ArrayBuffer, SharedArrayBuffer, DataView, typed arrays, Atomics.
#
# Data blocks are sparse: BufB[d,i] holds only bytes that were ever written
# non-zero, and bytes at or beyond a buffer's length are always zero.  Pages
# (1 KiB) that were touched are listed in BufPl so large ranges can be
# cleared/copied without visiting every index.
#
# Buffer objects (Kind "ArrayBuffer"/"SharedArrayBuffer"; key present in BufD):
#   BufD[b] data block id (0 once detached)   BufL[b] byte length
#   BufMax[b] max byte length, -1 if fixed    BufDet[b] BufSh[b] BufIm[b] flags
# DataView objects: DvBuf[v] DvOff[v] DvLen[v] (-1 = tracks buffer length).
# Typed arrays (Kind "TypedArray", key present in TaBuf):
#   TaBuf TaOff TaLen (-1 = length-tracking) TaKind TaSz TaCd TaBig
# Element codes: i8 u8 c8 i16 u16 i32 u32 f16 f32 f64 bi bu.
# Dispatch: BufG[name] group, BufSfx[name] method token after the last dot.

function buffer_init(   i, n, names, k, c, p, ab, sab, dv, ta, tp, u8, at, sz, f) {
    if (!BufReady) {
        BufReady = 1
        n = split("Int8Array i8 1 Uint8Array u8 1 Uint8ClampedArray c8 1 Int16Array i16 2 Uint16Array u16 2 Int32Array i32 4 Uint32Array u32 4 Float16Array f16 2 Float32Array f32 4 Float64Array f64 8 BigInt64Array bi 8 BigUint64Array bu 8", names, " ")
        BufKinds = 0
        for (i = 1; i <= n; i += 3) {
            k = names[i]
            BufKind[++BufKinds] = k
            BufCd[k] = names[i + 1]
            BufSz[k] = names[i + 2] + 0
        }
        n = split("Int8 i8 1 Uint8 u8 1 Int16 i16 2 Uint16 u16 2 Int32 i32 4 Uint32 u32 4 Float16 f16 2 Float32 f32 4 Float64 f64 8 BigInt64 bi 8 BigUint64 bu 8", names, " ")
        for (i = 1; i <= n; i += 3) {
            BufDvName[++BufDvN] = names[i]
            BufDvCd[names[i]] = names[i + 1]
            BufDvSz[names[i]] = names[i + 2] + 0
        }
        BufHex = "0123456789abcdef"
    }
    # ArrayBuffer
    ab = ctor("ArrayBuffer", 1); p = I[R, "ArrayBuffer.prototype"]
    buffer_route("ArrayBuffer")
    buffer_method(ab, "isView", "ArrayBuffer.isView", 1)
    buffer_getter(ab, W["species"], "ArrayBuffer.species", "get [Symbol.species]")
    buffer_getter(p, str("byteLength"), "ArrayBuffer.prototype.byteLength", "get byteLength")
    buffer_getter(p, str("maxByteLength"), "ArrayBuffer.prototype.maxByteLength", "get maxByteLength")
    buffer_getter(p, str("resizable"), "ArrayBuffer.prototype.resizable", "get resizable")
    buffer_getter(p, str("detached"), "ArrayBuffer.prototype.detached", "get detached")
    buffer_getter(p, str("immutable"), "ArrayBuffer.prototype.immutable", "get immutable")
    buffer_method(p, "slice", "ArrayBuffer.prototype.slice", 2)
    buffer_method(p, "sliceToImmutable", "ArrayBuffer.prototype.sliceToImmutable", 2)
    buffer_method(p, "resize", "ArrayBuffer.prototype.resize", 1)
    buffer_method(p, "transfer", "ArrayBuffer.prototype.transfer", 0)
    buffer_method(p, "transferToFixedLength", "ArrayBuffer.prototype.transferToFixedLength", 0)
    buffer_method(p, "transferToImmutable", "ArrayBuffer.prototype.transferToImmutable", 0)
    define(p, W["toStringTag"], str("ArrayBuffer"), "c")
    # SharedArrayBuffer
    sab = ctor("SharedArrayBuffer", 1); p = I[R, "SharedArrayBuffer.prototype"]
    buffer_route("SharedArrayBuffer")
    buffer_getter(sab, W["species"], "SharedArrayBuffer.species", "get [Symbol.species]")
    buffer_getter(p, str("byteLength"), "SharedArrayBuffer.prototype.byteLength", "get byteLength")
    buffer_getter(p, str("growable"), "SharedArrayBuffer.prototype.growable", "get growable")
    buffer_getter(p, str("maxByteLength"), "SharedArrayBuffer.prototype.maxByteLength", "get maxByteLength")
    buffer_method(p, "grow", "SharedArrayBuffer.prototype.grow", 1)
    buffer_method(p, "slice", "SharedArrayBuffer.prototype.slice", 2)
    define(p, W["toStringTag"], str("SharedArrayBuffer"), "c")
    # DataView
    dv = ctor("DataView", 1); p = I[R, "DataView.prototype"]
    buffer_route("DataView")
    buffer_getter(p, str("buffer"), "DataView.prototype.buffer", "get buffer")
    buffer_getter(p, str("byteLength"), "DataView.prototype.byteLength", "get byteLength")
    buffer_getter(p, str("byteOffset"), "DataView.prototype.byteOffset", "get byteOffset")
    for (i = 1; i <= BufDvN; i++) {
        k = BufDvName[i]
        buffer_method(p, "get" k, "DataView.prototype.get" k, 1)
        buffer_method(p, "set" k, "DataView.prototype.set" k, 2)
    }
    define(p, W["toStringTag"], str("DataView"), "c")
    # %TypedArray%
    ta = ctor("TypedArray", 0); tp = I[R, "TypedArray.prototype"]
    remove(Global[R], str("TypedArray"), 0)
    buffer_route("TypedArray")
    buffer_method(ta, "from", "TypedArray.from", 1)
    buffer_method(ta, "of", "TypedArray.of", 0)
    buffer_getter(ta, W["species"], "TypedArray.species", "get [Symbol.species]")
    buffer_getter(tp, str("buffer"), "TypedArray.prototype.buffer", "get buffer")
    buffer_getter(tp, str("byteLength"), "TypedArray.prototype.byteLength", "get byteLength")
    buffer_getter(tp, str("byteOffset"), "TypedArray.prototype.byteOffset", "get byteOffset")
    buffer_getter(tp, str("length"), "TypedArray.prototype.length", "get length")
    buffer_getter(tp, W["toStringTag"], "TypedArray.prototype.toStringTag", "get [Symbol.toStringTag]")
    n = split("at 1 copyWithin 2 entries 0 every 1 fill 1 filter 1 find 1 findIndex 1 findLast 1 findLastIndex 1 forEach 1 includes 1 indexOf 1 join 1 keys 0 lastIndexOf 1 map 1 reduce 1 reduceRight 1 reverse 0 set 1 slice 2 some 1 sort 1 subarray 2 toLocaleString 0 toReversed 0 toSorted 1 values 0 with 2", names, " ")
    for (i = 1; i <= n; i += 2) {
        f = buffer_method(tp, names[i], "TypedArray.prototype." names[i], names[i + 1] + 0)
        if (names[i] == "values") define(tp, W["iterator"], f, "wc")
    }
    define(tp, str("toString"), get(I[R, "Array.prototype"], str("toString")), "wc")
    for (i = 1; i <= BufKinds; i++) {
        k = BufKind[i]; sz = BufSz[k]
        c = ctor(k, 3); p = I[R, k ".prototype"]
        Proto[c] = ta; Proto[p] = tp
        define(c, str("BYTES_PER_ELEMENT"), num(sz), "")
        define(p, str("BYTES_PER_ELEMENT"), num(sz), "")
        BufG[k] = "TA"; BufSfx[k] = ""
    }
    u8 = I[R, "Uint8Array"]; p = I[R, "Uint8Array.prototype"]
    buffer_method(u8, "fromBase64", "Uint8Array.fromBase64", 1)
    buffer_method(u8, "fromHex", "Uint8Array.fromHex", 1)
    buffer_method(p, "setFromBase64", "Uint8Array.prototype.setFromBase64", 1)
    buffer_method(p, "setFromHex", "Uint8Array.prototype.setFromHex", 1)
    buffer_method(p, "toBase64", "Uint8Array.prototype.toBase64", 0)
    buffer_method(p, "toHex", "Uint8Array.prototype.toHex", 0)
    # Atomics
    at = obj(I[R, "Object.prototype"], "Object")
    I[R, "Atomics"] = at
    global("Atomics", at)
    n = split("add 3 and 3 compareExchange 4 exchange 3 isLockFree 1 load 2 notify 3 or 3 pause 0 store 3 sub 3 wait 4 waitAsync 4 xor 3", names, " ")
    for (i = 1; i <= n; i += 2) buffer_method(at, names[i], "Atomics." names[i], names[i + 1] + 0)
    define(at, W["toStringTag"], str("Atomics"), "c")
}

# Register a dispatch name: group is the text before the first dot.
function buffer_route(dispatch,   i, g) {
    i = index(dispatch, ".")
    g = i ? substr(dispatch, 1, i - 1) : dispatch
    BufG[dispatch] = g
    match(dispatch, /[^.]+$/)
    BufSfx[dispatch] = i ? substr(dispatch, RSTART) : ""
}
function buffer_method(owner, prop, dispatch, arity) {
    buffer_route(dispatch)
    return method(owner, prop, dispatch, arity)
}
function buffer_getter(owner, key, dispatch, display,   f) {
    buffer_route(dispatch)
    f = native(dispatch, display, 0)
    accessor(owner, key, f, U, "c")
    return f
}

function buffer_call(name, self, argc, base, nt,   g, m) {
    if (!(name in BufG)) return 0
    g = BufG[name]; m = BufSfx[name]
    if (g == "TA") return buffer_ta_construct(name, argc, base, nt)
    if (g == "ArrayBuffer") return buffer_ab_call(m, self, argc, base, nt)
    if (g == "SharedArrayBuffer") return buffer_sab_call(m, self, argc, base, nt)
    if (g == "DataView") return buffer_dv_call(m, self, argc, base, nt)
    if (g == "TypedArray") return buffer_tp_call(m, self, argc, base, nt)
    if (g == "Uint8Array") return buffer_u8_call(m, self, argc, base)
    if (g == "Atomics") return buffer_at_call(m, argc, base)
    return 0
}

# ---------------------------------------------------------------- numbers

function buffer_min(a, b) { return a < b ? a : b }
function buffer_max(a, b) { return a > b ? a : b }

# 2^k as a double for -1074 <= k <= 1023 (awk's ^ is inexact for negative
# exponents under gawk, so compose from exactly representable halves).
function buffer_p2(k) {
    if (k >= 0) return 2 ^ k
    if (k >= -1022) return 1 / (2 ^ (-k))
    if (k < -1074) return 0
    return (1 / (2 ^ 1022)) * (1 / (2 ^ (-1022 - k)))
}
function buffer_nv(n) { return n == NZERO ? 0 : N[n] }

# ToIntegerOrInfinity as an AWK number (+-1e300 stand for infinities).
function buffer_int(v,   n, x) {
    n = tonum(v)
    if (EX || FAULT) return 0
    if (n == NAN) return 0
    if (n == PINF) return 1e300
    if (n == NINF) return -1e300
    x = buffer_nv(n)
    return x - (x % 1)
}
function buffer_toindex(v,   n) {
    if (v == U) return 0
    n = buffer_int(v)
    if (EX || FAULT) return 0
    if (n < 0 || n > 9007199254740991) {
        fail("RangeError", "Invalid index")
        return 0
    }
    return n
}
function buffer_tolength(v,   n) {
    n = buffer_int(v)
    if (n <= 0) return 0
    return n > 9007199254740991 ? 9007199254740991 : n
}
# Relative index clamped into [0,len] (ToIntegerOrInfinity already applied).
function buffer_rel(n, len) {
    if (n < 0) { n = len + n; return n < 0 ? 0 : n }
    return n > len ? len : n
}
# Coerce argument v and clamp as a relative index; undefined yields dflt.
function buffer_relarg(v, len, dflt,   n) {
    if (v == U) return dflt
    n = buffer_int(v)
    return buffer_rel(n, len)
}
# Integer AWK number -> JS number id (infinities by sentinel).
function buffer_numid(x) {
    if (x >= 1e300) return PINF
    if (x <= -1e300) return NINF
    return num(x == 0 ? 0 : x)
}

# ---------------------------------------------------------------- data blocks

function buffer_rb(d, i) { return (d, i) in BufB ? BufB[d, i] : 0 }
function buffer_wb(d, i, v,   p) {
    if (!((d, i) in BufB)) {
        if (v == 0) return
        p = int(i / 1024)
        if (!((d, p) in BufPg)) { BufPg[d, p] = 1; BufPl[d, ++BufPn[d]] = p }
    }
    BufB[d, i] = v
}
# Zero bytes [lo,hi) of block d.
function buffer_zero(d, lo, hi,   a, j, p, s, e) {
    if (hi - lo <= 8192) {
        for (a = lo; a < hi; a++) if ((d, a) in BufB) BufB[d, a] = 0
        return
    }
    for (j = 1; j <= BufPn[d]; j++) {
        p = BufPl[d, j]; s = p * 1024; e = s + 1024
        if (s < lo) s = lo
        if (e > hi) e = hi
        for (a = s; a < e; a++) if ((d, a) in BufB) BufB[d, a] = 0
    }
}
# Copy n bytes from block sd to a different block dd (ascending).
function buffer_cp(sd, si, dd, di, n,   i, j, p, s, e, a) {
    if (n <= 8192) {
        for (i = 0; i < n; i++) buffer_wb(dd, di + i, buffer_rb(sd, si + i))
        return
    }
    buffer_zero(dd, di, di + n)
    for (j = 1; j <= BufPn[sd]; j++) {
        p = BufPl[sd, j]; s = p * 1024; e = s + 1024
        if (s < si) s = si
        if (e > si + n) e = si + n
        for (a = s; a < e; a++) if ((sd, a) in BufB) buffer_wb(dd, di + a - si, BufB[sd, a])
    }
}
# Overlap-safe copy within one block.
function buffer_mv(d, si, di, n,   i) {
    if (si < di && di < si + n) for (i = n - 1; i >= 0; i--) buffer_wb(d, di + i, buffer_rb(d, si + i))
    else for (i = 0; i < n; i++) buffer_wb(d, di + i, buffer_rb(d, si + i))
}

# Raw bytes <-> BufT[0..size-1] (little-endian order; le=0 reverses).
function buffer_load(d, pos, size, le,   i) {
    for (i = 0; i < size; i++) BufT[le ? i : size - 1 - i] = buffer_rb(d, pos + i)
}
function buffer_store(d, pos, size, le,   i) {
    for (i = 0; i < size; i++) buffer_wb(d, pos + i, BufT[le ? i : size - 1 - i])
}

# ---------------------------------------------------------------- element codecs

# Encode numeric/BigInt value id n as element code into BufT[0..size-1].
function buffer_enc(code, size, n,   x, m, i, f, d, hx) {
    if (code == "bi" || code == "bu") {
        hx = big_tohex64(n)
        for (i = 0; i < 8; i++) BufT[i] = hexnum(substr(hx, 15 - 2 * i, 2))
        return
    }
    if (code == "f64") return buffer_encf(n, 11, 52, 8)
    if (code == "f32") return buffer_encf(n, 8, 23, 4)
    if (code == "f16") return buffer_encf(n, 5, 10, 2)
    if (n == NAN || n == PINF || n == NINF) x = (code == "c8" && n == PINF) ? 255 : 0
    else {
        x = buffer_nv(n)
        if (code == "c8") {
            if (x <= 0) x = 0
            else if (x >= 255) x = 255
            else {
                f = x - (x % 1); d = x - f
                if (d > 0.5 || (d == 0.5 && f % 2 == 1)) f++
                x = f
            }
        } else x = x - (x % 1)
    }
    if (code != "c8") {
        m = size == 1 ? 256 : (size == 2 ? 65536 : 4294967296)
        x = x % m
        if (x < 0) x += m
    }
    for (i = 0; i < size; i++) { BufT[i] = x % 256; x = (x - x % 256) / 256 }
}

function buffer_encf(n, eb, mb, size,   neg, x, E, M, e, bias, emin, r, k, k1, fl, d, i, n8, rb, hh, top, lim) {
    neg = 0; top = buffer_p2(eb) - 1
    if (n == NAN) { E = top; M = buffer_p2(mb - 1) }
    else if (n == PINF) { E = top; M = 0 }
    else if (n == NINF) { neg = 1; E = top; M = 0 }
    else {
        x = buffer_nv(n)
        if (n == NZERO || x < 0) neg = 1
        if (x < 0) x = -x
        if (x == 0) { E = 0; M = 0 }
        else {
            bias = buffer_p2(eb - 1) - 1; emin = 1 - bias
            e = int(log(x) / 0.6931471805599453)
            while (e > -1074 && buffer_p2(e) > x) e--
            while (e < 1023 && buffer_p2(e + 1) <= x) e++
            if (e < emin) e = emin
            k = mb - e; k1 = int(k / 2)
            r = x * buffer_p2(k1) * buffer_p2(k - k1)
            fl = r - (r % 1); d = r - fl
            if (d > 0.5 || (d == 0.5 && fl % 2 == 1)) fl++
            lim = buffer_p2(mb)
            if (fl >= 2 * lim) { fl = fl / 2; e++ }
            if (fl >= lim) { E = e + bias; M = fl - lim } else { E = 0; M = fl }
            if (E >= top) { E = top; M = 0 }
        }
    }
    n8 = int(mb / 8); rb = mb % 8
    for (i = 0; i < n8; i++) { BufT[i] = M % 256; M = (M - M % 256) / 256 }
    hh = M + E * buffer_p2(rb) + neg * buffer_p2(rb + eb)
    for (i = n8; i < size; i++) { BufT[i] = hh % 256; hh = (hh - hh % 256) / 256 }
}

# Decode BufT[0..size-1] as element code to a JS value id.
function buffer_dec(code, size,   u, i, m, hx, b) {
    if (code == "bi" || code == "bu") {
        hx = ""
        for (i = 7; i >= 0; i--) {
            b = BufT[i]
            hx = hx substr(BufHex, int(b / 16) + 1, 1) substr(BufHex, b % 16 + 1, 1)
        }
        return big_fromhex64(hx, code == "bi")
    }
    if (code == "f64") return buffer_decf(11, 52, 8)
    if (code == "f32") return buffer_decf(8, 23, 4)
    if (code == "f16") return buffer_decf(5, 10, 2)
    u = 0; m = 1
    for (i = 0; i < size; i++) { u += BufT[i] * m; m *= 256 }
    if (code == "i8" || code == "i16" || code == "i32") {
        if (u >= m / 2) u -= m
    }
    return num(u)
}

function buffer_decf(eb, mb, size,   n8, rb, M, hh, i, mul, m8, p, E, neg, bias, x, top) {
    n8 = int(mb / 8); rb = mb % 8; M = 0; mul = 1
    for (i = 0; i < n8; i++) { M += BufT[i] * mul; mul *= 256 }
    m8 = mul; hh = 0; mul = 1
    for (i = n8; i < size; i++) { hh += BufT[i] * mul; mul *= 256 }
    p = buffer_p2(rb)
    M += (hh % p) * m8
    hh = (hh - hh % p) / p
    top = buffer_p2(eb)
    E = hh % top
    neg = (hh - E) / top
    bias = buffer_p2(eb - 1) - 1
    if (E == top - 1) return M == 0 ? (neg ? NINF : PINF) : NAN
    if (E == 0) {
        if (M == 0) return neg ? NZERO : num(0)
        x = M * buffer_p2(1 - bias - mb)
    } else x = (buffer_p2(mb) + M) * buffer_p2(E - bias - mb)
    return num(neg ? -x : x)
}

# ---------------------------------------------------------------- buffer objects

function buffer_isab(b) { return (b in BufD) }
function buffer_alloc_block(   d) {
    if (BufFreeN) {
        d = BufFree[BufFreeN]; delete BufFree[BufFreeN]; BufFreeN--
        return d
    }
    return ++BufN
}
function buffer_free_block(d,   j, p, a, s) {
    if (d <= 0) return
    for (j = 1; j <= BufPn[d]; j++) {
        p = BufPl[d, j]; delete BufPg[d, p]
        s = p * 1024
        for (a = s; a < s + 1024; a++) if ((d, a) in BufB) delete BufB[d, a]
        delete BufPl[d, j]
    }
    BufPn[d] = 0
    BufFree[++BufFreeN] = d
}
function buffer_mkab(proto, len, max, shared,   b) {
    b = obj(proto, shared ? "SharedArrayBuffer" : "ArrayBuffer")
    BufD[b] = buffer_alloc_block(); BufL[b] = len; BufMax[b] = max
    BufDet[b] = 0; BufSh[b] = shared; BufIm[b] = 0
    if (len > 0) GcBufPending += len
    return b
}
# AllocateArrayBuffer / AllocateSharedArrayBuffer; max < 0 means fixed length.
function buffer_ab_new(nt, len, max, shared,   proto) {
    if (max >= 0 && len > max) return fail("RangeError", "byteLength exceeds maxByteLength")
    proto = ordinary_proto(nt, shared ? "SharedArrayBuffer.prototype" : "ArrayBuffer.prototype")
    if (EX || FAULT) return U
    if (len > 4294967296 || max > 4294967296) return fail("RangeError", "Array buffer allocation failed")
    return buffer_mkab(proto, len, max, shared)
}
function buffer_maxopt(opt,   v) {
    if (!isobj(opt)) return -1
    v = get(opt, str("maxByteLength"))
    if (EX || FAULT || v == U) return -1
    return buffer_toindex(v)
}
function buffer_detach(b) {
    if (!isobj(b) || !(b in BufD) || BufSh[b] || BufIm[b]) return fail("TypeError", "not a detachable ArrayBuffer")
    buffer_free_block(BufD[b])
    BufDet[b] = 1; BufD[b] = 0; BufL[b] = 0
    return NIL
}
# Receiver check: ArrayBuffer (shared=0) or SharedArrayBuffer (shared=1).
function buffer_this(self, shared) {
    if (isobj(self) && (self in BufD) && BufSh[self] == shared) return 1
    fail("TypeError", shared ? "not a SharedArrayBuffer" : "not an ArrayBuffer")
    return 0
}
# SpeciesConstructor(o, intrinsic name).
function buffer_species(o, defname,   c, s) {
    c = get(o, str("constructor"))
    if (EX || FAULT) return U
    if (c == U) return I[R, defname]
    if (!isobj(c)) return fail("TypeError", "constructor is not an object")
    s = get(c, W["species"])
    if (EX || FAULT) return U
    if (s == U || s == NIL) return I[R, defname]
    if (isctor(s)) return s
    return fail("TypeError", "species is not a constructor")
}

function buffer_ab_call(m, self, argc, base, nt,   len, max, o, nw, first, fin, nl, cur, a, b, fixed) {
    if (m == "") {
        if (!nt) return fail("TypeError", "Constructor ArrayBuffer requires 'new'")
        len = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
        max = buffer_maxopt(arg(base, argc, 2)); if (EX || FAULT) return U
        return buffer_ab_new(nt, len, max, 0)
    }
    if (m == "isView") {
        a = arg(base, argc, 1)
        return bool(isobj(a) && ((a in TaBuf) || (a in DvBuf)))
    }
    if (m == "species") return self
    if (!buffer_this(self, 0)) return U
    if (m == "byteLength") return num(BufL[self])
    if (m == "maxByteLength") return num(BufDet[self] ? 0 : (BufMax[self] >= 0 ? BufMax[self] : BufL[self]))
    if (m == "resizable") return bool(BufMax[self] >= 0)
    if (m == "detached") return bool(BufDet[self])
    if (m == "immutable") return bool(BufIm[self])
    if (m == "slice") {
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        len = BufL[self]
        first = buffer_relarg(arg(base, argc, 1), len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(arg(base, argc, 2), len, len); if (EX || FAULT) return U
        nl = buffer_max(fin - first, 0)
        a = buffer_species(self, "ArrayBuffer"); if (EX || FAULT) return U
        nw = vm_construct(a, a, 1, num(nl)); if (EX || FAULT) return U
        if (!isobj(nw) || !(nw in BufD) || BufSh[nw]) return fail("TypeError", "species did not return an ArrayBuffer")
        if (BufIm[nw]) return fail("TypeError", "species returned an immutable ArrayBuffer")
        if (BufDet[nw]) return fail("TypeError", "species returned a detached ArrayBuffer")
        if (nw == self) return fail("TypeError", "species returned the same ArrayBuffer")
        if (BufL[nw] < nl) return fail("TypeError", "species ArrayBuffer too small")
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        cur = BufL[self]
        if (first < cur) buffer_cp(BufD[self], first, BufD[nw], 0, buffer_min(nl, cur - first))
        return nw
    }
    if (m == "sliceToImmutable") {
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        len = BufL[self]
        first = buffer_relarg(arg(base, argc, 1), len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(arg(base, argc, 2), len, len); if (EX || FAULT) return U
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        nl = buffer_max(fin - first, 0)
        if (first > BufL[self] || fin > BufL[self]) return fail("RangeError", "ArrayBuffer was resized")
        nw = buffer_ab_new(0, nl, -1, 0); if (EX || FAULT) return U
        buffer_cp(BufD[self], first, BufD[nw], 0, nl)
        BufIm[nw] = 1
        return nw
    }
    if (m == "resize") {
        if (BufMax[self] < 0) return fail("TypeError", "ArrayBuffer is not resizable")
        nl = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        if (nl > BufMax[self]) return fail("RangeError", "new length exceeds maxByteLength")
        if (nl < BufL[self]) buffer_zero(BufD[self], nl, BufL[self])
        BufL[self] = nl
        return U
    }
    if (m == "transfer" || m == "transferToFixedLength" || m == "transferToImmutable") {
        a = arg(base, argc, 1)
        nl = (a == U) ? BufL[self] : buffer_toindex(a)
        if (EX || FAULT) return U
        if (BufDet[self]) return fail("TypeError", "ArrayBuffer is detached")
        if (BufIm[self]) return fail("TypeError", "ArrayBuffer is immutable")
        max = (m == "transfer" && BufMax[self] >= 0) ? BufMax[self] : -1
        nw = buffer_ab_new(0, nl, max, 0); if (EX || FAULT) return U
        buffer_cp(BufD[self], 0, BufD[nw], 0, buffer_min(nl, BufL[self]))
        if (m == "transferToImmutable") BufIm[nw] = 1
        buffer_free_block(BufD[self])
        BufDet[self] = 1; BufD[self] = 0; BufL[self] = 0
        return nw
    }
    return 0
}

function buffer_sab_call(m, self, argc, base, nt,   len, max, nw, first, fin, nl, a, cur) {
    if (m == "") {
        if (!nt) return fail("TypeError", "Constructor SharedArrayBuffer requires 'new'")
        len = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
        max = buffer_maxopt(arg(base, argc, 2)); if (EX || FAULT) return U
        return buffer_ab_new(nt, len, max, 1)
    }
    if (m == "species") return self
    if (!buffer_this(self, 1)) return U
    if (m == "byteLength") return num(BufL[self])
    if (m == "growable") return bool(BufMax[self] >= 0)
    if (m == "maxByteLength") return num(BufMax[self] >= 0 ? BufMax[self] : BufL[self])
    if (m == "grow") {
        if (BufMax[self] < 0) return fail("TypeError", "SharedArrayBuffer is not growable")
        nl = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
        if (nl > BufMax[self] || nl < BufL[self]) return fail("RangeError", "invalid new length")
        BufL[self] = nl
        return U
    }
    if (m == "slice") {
        len = BufL[self]
        first = buffer_relarg(arg(base, argc, 1), len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(arg(base, argc, 2), len, len); if (EX || FAULT) return U
        nl = buffer_max(fin - first, 0)
        a = buffer_species(self, "SharedArrayBuffer"); if (EX || FAULT) return U
        nw = vm_construct(a, a, 1, num(nl)); if (EX || FAULT) return U
        if (!isobj(nw) || !(nw in BufD) || !BufSh[nw]) return fail("TypeError", "species did not return a SharedArrayBuffer")
        if (nw == self) return fail("TypeError", "species returned the same SharedArrayBuffer")
        if (BufL[nw] < nl) return fail("TypeError", "species SharedArrayBuffer too small")
        buffer_cp(BufD[self], first, BufD[nw], 0, nl)
        return nw
    }
    return 0
}

# ---------------------------------------------------------------- DataView

# Out-of-bounds test for a DataView (detached counts as out of bounds).
function buffer_dv_oob(v,   b, bl) {
    b = DvBuf[v]
    if (BufDet[b]) return 1
    bl = BufL[b]
    if (DvLen[v] < 0) return DvOff[v] > bl
    return DvOff[v] + DvLen[v] > bl
}
function buffer_dv_size(v) { return DvLen[v] < 0 ? BufL[DvBuf[v]] - DvOff[v] : DvLen[v] }

function buffer_dv_call(m, self, argc, base, nt,   b, off, len, proto, o, fixed, bl, kind, code, sz, idx, le, n, d, a) {
    if (m == "") {
        if (!nt) return fail("TypeError", "Constructor DataView requires 'new'")
        b = arg(base, argc, 1)
        if (!isobj(b) || !(b in BufD)) return fail("TypeError", "DataView requires an ArrayBuffer")
        off = buffer_toindex(arg(base, argc, 2)); if (EX || FAULT) return U
        if (BufDet[b]) return fail("TypeError", "ArrayBuffer is detached")
        bl = BufL[b]
        if (off > bl) return fail("RangeError", "start offset is outside the bounds of the buffer")
        fixed = BufMax[b] < 0
        a = arg(base, argc, 3)
        if (a == U) len = fixed ? bl - off : -1
        else {
            len = buffer_toindex(a); if (EX || FAULT) return U
            if (off + len > bl) return fail("RangeError", "invalid DataView length")
        }
        proto = ordinary_proto(nt, "DataView.prototype"); if (EX || FAULT) return U
        if (BufDet[b]) return fail("TypeError", "ArrayBuffer is detached")
        bl = BufL[b]
        if (off > bl) return fail("RangeError", "start offset is outside the bounds of the buffer")
        if (a != U && off + len > bl) return fail("RangeError", "invalid DataView length")
        o = obj(proto, "DataView")
        DvBuf[o] = b; DvOff[o] = off; DvLen[o] = len
        return o
    }
    if (!isobj(self) || !(self in DvBuf)) return fail("TypeError", "not a DataView")
    if (m == "buffer") return DvBuf[self]
    if (m == "byteLength") return num(buffer_dv_oob(self) ? 0 : buffer_dv_size(self))
    if (m == "byteOffset") return num(buffer_dv_oob(self) ? 0 : DvOff[self])
    kind = substr(m, 4)
    code = BufDvCd[kind]; sz = BufDvSz[kind]
    if (substr(m, 1, 3) == "get") {
        idx = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
        le = truth(arg(base, argc, 2))
        if (buffer_dv_oob(self)) return fail("TypeError", "DataView is out of bounds")
        if (idx + sz > buffer_dv_size(self)) return fail("RangeError", "offset is outside the bounds of the DataView")
        buffer_load(BufD[DvBuf[self]], DvOff[self] + idx, sz, le)
        return buffer_dec(code, sz)
    }
    if (BufIm[DvBuf[self]]) return fail("TypeError", "ArrayBuffer is immutable")
    idx = buffer_toindex(arg(base, argc, 1)); if (EX || FAULT) return U
    a = arg(base, argc, 2)
    n = (code == "bi" || code == "bu") ? big_tobigint(a) : tonum(a)
    if (EX || FAULT) return U
    le = truth(arg(base, argc, 3))
    if (buffer_dv_oob(self)) return fail("TypeError", "DataView is out of bounds")
    if (idx + sz > buffer_dv_size(self)) return fail("RangeError", "offset is outside the bounds of the DataView")
    buffer_enc(code, sz, n)
    buffer_store(BufD[DvBuf[self]], DvOff[self] + idx, sz, le)
    return U
}

# ---------------------------------------------------------------- typed array core

function ta_is(o) { return (o in TaBuf) }
function ta_oob(o) { return buffer_tlen(o) < 0 }
function ta_length(o,   n) { n = buffer_tlen(o); return n < 0 ? 0 : n }
function ta_len(o) { return ta_length(o) }
function ta_immutable(o) { return BufIm[TaBuf[o]] ? 1 : 0 }
function ta_get(o, i) { return buffer_elem(o, i) }

# Current element count: -2 not a typed array, -1 detached/out of bounds.
function buffer_tlen(o,   b, bl, off) {
    if (!(o in TaBuf)) return -2
    b = TaBuf[o]
    if (BufDet[b]) return -1
    bl = BufL[b]; off = TaOff[o]
    if (TaLen[o] < 0) {
        if (off > bl) return -1
        return int((bl - off) / TaSz[o])
    }
    if (off + TaLen[o] * TaSz[o] > bl) return -1
    return TaLen[o]
}
function buffer_k(i) { return str(sprintf("%.0f", i)) }

# CanonicalNumericIndexString classification, memoised per key id:
# -1 not canonical numeric, -2 canonical but never a valid index, else the index.
function buffer_cni(k,   s, c, n, x) {
    if (k in BufCn) return BufCn[k]
    if (T[k] != "string") return BufCn[k] = -1
    s = text(k); c = substr(s, 1, 1)
    if (s == "-0") return BufCn[k] = -2
    if (c !~ /[-0-9IN]/) return BufCn[k] = -1
    n = tonum(k)
    if (tostr(n) != k) return BufCn[k] = -1
    if (n == NAN || n == PINF || n == NINF) return BufCn[k] = -2
    x = N[n]
    if (x < 0 || x % 1 != 0) return BufCn[k] = -2
    return BufCn[k] = x
}
function ta_isnum(k) { return buffer_cni(k) != -1 }
function ta_valid(o, k,   i) {
    i = buffer_cni(k)
    return i >= 0 && i < buffer_tlen(o)
}
function ta_numidx(o, k,   n) {
    if (T[k] != "number") return -1
    if (k == v_zero || k == NZERO) return buffer_tlen(o) > 0 ? 0 : -1
    if (k == NAN || k == PINF || k == NINF) return -1
    n = N[k]
    if (n < 0 || n != int(n)) return -1
    if (n >= buffer_tlen(o)) return -1
    return int(n)
}
function ta_getidx(o, k,   i) {
    i = buffer_cni(k)
    if (i >= 0 && i < buffer_tlen(o)) return buffer_tget(o, i)
    return U
}
function ta_setidx(o, k, v,   i, n) {
    n = buffer_conv(o, v)
    if (EX || FAULT) return U
    i = buffer_cni(k)
    if (i >= 0 && i < buffer_tlen(o) && !BufIm[TaBuf[o]]) buffer_tset(o, i, n)
    return v
}
function ta_numset(o, i, v,   n) {
    n = buffer_conv(o, v)
    if (EX || FAULT) return 0
    if (!BufIm[TaBuf[o]]) buffer_tset(o, i, n)
    return 1
}

function buffer_tget(o, i,   sz) {
    sz = TaSz[o]
    buffer_load(BufD[TaBuf[o]], TaOff[o] + i * sz, sz, 1)
    return buffer_dec(TaCd[o], sz)
}
function buffer_tset(o, i, n,   sz) {
    sz = TaSz[o]
    buffer_enc(TaCd[o], sz, n)
    buffer_store(BufD[TaBuf[o]], TaOff[o] + i * sz, sz, 1)
}
# TypedArrayGetElement for an AWK integer index.
function buffer_elem(o, i) {
    if (i >= 0 && i < buffer_tlen(o)) return buffer_tget(o, i)
    return U
}
# ToBigInt / ToNumber according to the array's content type.
function buffer_conv(o, v) { return TaBig[o] ? big_tobigint(v) : tonum(v) }
# TypedArraySetElement for an AWK integer index; returns 0 when conversion threw.
function buffer_setel(o, i, v,   n) {
    n = buffer_conv(o, v)
    if (EX || FAULT) return 0
    if (i >= 0 && i < buffer_tlen(o) && !BufIm[TaBuf[o]]) buffer_tset(o, i, n)
    return 1
}
# ValidateTypedArray: element count, or -1 with TypeError raised.
function buffer_validate(o, wr,   n) {
    if (!isobj(o) || !(o in TaBuf)) { fail("TypeError", "not a typed array"); return -1 }
    n = buffer_tlen(o)
    if (n < 0) { fail("TypeError", "typed array is detached or out of bounds"); return -1 }
    if (wr && BufIm[TaBuf[o]]) { fail("TypeError", "ArrayBuffer is immutable"); return -1 }
    return n
}

function buffer_ta_make(kind, proto,   o) {
    o = obj(proto, "TypedArray")
    TaKind[o] = kind; TaSz[o] = BufSz[kind]; TaCd[o] = BufCd[kind]
    TaBig[o] = (BufCd[kind] == "bi" || BufCd[kind] == "bu")
    return o
}
function buffer_ta_attach(o, b, off, len) { TaBuf[o] = b; TaOff[o] = off; TaLen[o] = len }
# AllocateTypedArrayBuffer: back o with a fresh ArrayBuffer of len elements.
function buffer_ta_alloc(o, len,   b) {
    b = buffer_ab_new(0, len * TaSz[o], -1, 0)
    if (EX || FAULT) return U
    buffer_ta_attach(o, b, 0, len)
    return o
}

# Collect an iterator's values into BufLs[id,1..n]; returns n or -1 on error.
function buffer_itlist(src, meth, id,   it, nx, r, n, d) {
    it = invoke(meth, src, 0)
    if (EX || FAULT) return -1
    if (!isobj(it)) { fail("TypeError", "iterator is not an object"); return -1 }
    nx = get(it, str("next"))
    if (EX || FAULT) return -1
    n = 0
    for (;;) {
        r = invoke(nx, it, 0)
        if (EX || FAULT) return -1
        if (!isobj(r)) { fail("TypeError", "iterator result is not an object"); return -1 }
        d = get(r, str("done")); if (EX || FAULT) return -1
        if (truth(d)) break
        BufLs[id, ++n] = get(r, str("value"))
        if (EX || FAULT) return -1
    }
    return n
}

function buffer_ta_construct(kind, argc, base, nt,   a, proto, o, len, m, id, n, k, v, x) {
    if (!nt) return fail("TypeError", "Constructor " kind " requires 'new'")
    a = arg(base, argc, 1)
    if (!isobj(a)) {
        len = buffer_toindex(a); if (EX || FAULT) return U
        proto = ordinary_proto(nt, kind ".prototype"); if (EX || FAULT) return U
        return buffer_ta_alloc(buffer_ta_make(kind, proto), len)
    }
    proto = ordinary_proto(nt, kind ".prototype"); if (EX || FAULT) return U
    o = buffer_ta_make(kind, proto)
    if (a in TaBuf) return buffer_ta_from_ta(o, a)
    if (a in BufD) return buffer_ta_from_buf(o, a, arg(base, argc, 2), arg(base, argc, 3))
    m = get(a, W["iterator"]); if (EX || FAULT) return U
    if (m != U && m != NIL) {
        if (!callable(m)) return fail("TypeError", "@@iterator is not a function")
        id = ++BufCall
        n = buffer_itlist(a, m, id); if (n < 0) return U
        if (buffer_ta_alloc(o, n) == U) return U
        for (k = 1; k <= n; k++) {
            x = buffer_conv(o, BufLs[id, k]); if (EX || FAULT) return U
            buffer_tset(o, k - 1, x)
        }
        return o
    }
    n = buffer_tolength(get(a, str("length"))); if (EX || FAULT) return U
    if (buffer_ta_alloc(o, n) == U) return U
    for (k = 0; k < n; k++) {
        v = get(a, buffer_k(k)); if (EX || FAULT) return U
        x = buffer_conv(o, v); if (EX || FAULT) return U
        buffer_tset(o, k, x)
    }
    return o
}

function buffer_ta_from_ta(o, src,   n, i) {
    n = buffer_tlen(src)
    if (n < 0) return fail("TypeError", "source typed array is detached or out of bounds")
    if (buffer_ta_alloc(o, n) == U) return U
    if (TaBig[o] != TaBig[src]) return fail("TypeError", "cannot mix BigInt and other types")
    if (TaCd[o] == TaCd[src]) buffer_cp(BufD[TaBuf[src]], TaOff[src], BufD[TaBuf[o]], 0, n * TaSz[o])
    else for (i = 0; i < n; i++) buffer_tset(o, i, buffer_tget(src, i))
    return o
}

function buffer_ta_from_buf(o, b, offarg, lenarg,   off, len, bl, sz, nb) {
    sz = TaSz[o]
    off = buffer_toindex(offarg); if (EX || FAULT) return U
    if (off % sz) return fail("RangeError", "start offset must be a multiple of " sz)
    len = -1
    if (lenarg != U) { len = buffer_toindex(lenarg); if (EX || FAULT) return U }
    if (BufDet[b]) return fail("TypeError", "ArrayBuffer is detached")
    bl = BufL[b]
    if (lenarg == U) {
        if (BufMax[b] >= 0) {
            if (off > bl) return fail("RangeError", "start offset is outside the bounds of the buffer")
            buffer_ta_attach(o, b, off, -1)
            return o
        }
        if (bl % sz) return fail("RangeError", "byte length must be a multiple of " sz)
        nb = bl - off
        if (nb < 0) return fail("RangeError", "start offset is outside the bounds of the buffer")
        len = nb / sz
    } else if (off + len * sz > bl) return fail("RangeError", "invalid typed array length")
    buffer_ta_attach(o, b, off, len)
    return o
}

# TypedArrayCreateFromConstructor.
function buffer_tcreate(c, wr, argc, a, b, d,   nw, len) {
    nw = vm_construct(c, c, argc, a, b, d)
    if (EX || FAULT) return U
    len = buffer_validate(nw, wr)
    if (len < 0) return U
    if (argc == 1 && T[a] == "number" && len < buffer_nv(a)) return fail("TypeError", "typed array is too small")
    return nw
}
function buffer_tspecies(ex, wr, argc, a, b, d,   c, r) {
    c = buffer_species(ex, TaKind[ex])
    if (EX || FAULT) return U
    r = buffer_tcreate(c, wr, argc, a, b, d)
    if (EX || FAULT) return U
    if (TaBig[r] != TaBig[ex]) return fail("TypeError", "content type mismatch")
    return r
}
function buffer_tsame(ex, len) { return buffer_tcreate(I[R, TaKind[ex]], 1, 1, num(len)) }

function buffer_ts_from(self, argc, base,   src, mapfn, thisarg, m, id, n, k, kv, mv, tgt, ao, mapping) {
    if (!isctor(self)) return fail("TypeError", "TypedArray.from: this is not a constructor")
    src = arg(base, argc, 1); mapfn = arg(base, argc, 2); thisarg = arg(base, argc, 3)
    mapping = (mapfn != U)
    if (mapping && !callable(mapfn)) return fail("TypeError", "TypedArray.from: mapper is not a function")
    if (src == U || src == NIL) return fail("TypeError", "TypedArray.from: source is null or undefined")
    m = get(src, W["iterator"]); if (EX || FAULT) return U
    if (m != U && m != NIL) {
        if (!callable(m)) return fail("TypeError", "@@iterator is not a function")
        id = ++BufCall
        n = buffer_itlist(src, m, id); if (n < 0) return U
        tgt = buffer_tcreate(self, 1, 1, num(n)); if (EX || FAULT) return U
        for (k = 0; k < n; k++) {
            kv = BufLs[id, k + 1]
            if (mapping) { kv = invoke(mapfn, thisarg, 2, kv, num(k)); if (EX || FAULT) return U }
            if (!buffer_setel(tgt, k, kv)) return U
        }
        return tgt
    }
    ao = box(src); if (EX || FAULT) return U
    n = buffer_tolength(get(ao, str("length"))); if (EX || FAULT) return U
    tgt = buffer_tcreate(self, 1, 1, num(n)); if (EX || FAULT) return U
    for (k = 0; k < n; k++) {
        kv = get(ao, buffer_k(k)); if (EX || FAULT) return U
        if (mapping) { kv = invoke(mapfn, thisarg, 2, kv, num(k)); if (EX || FAULT) return U }
        if (!buffer_setel(tgt, k, kv)) return U
    }
    return tgt
}
function buffer_ts_of(self, argc, base,   k, tgt) {
    if (!isctor(self)) return fail("TypeError", "TypedArray.of: this is not a constructor")
    tgt = buffer_tcreate(self, 1, 1, num(argc)); if (EX || FAULT) return U
    for (k = 0; k < argc; k++) if (!buffer_setel(tgt, k, arg(base, argc, k + 1))) return U
    return tgt
}

# ---------------------------------------------------------------- %TypedArray%.prototype

function buffer_tp_call(m, self, argc, base, nt,   n) {
    if (m == "") return fail("TypeError", "Abstract class TypedArray not directly constructable")
    if (m == "species") return self
    if (m == "from") return buffer_ts_from(self, argc, base)
    if (m == "of") return buffer_ts_of(self, argc, base)
    if (m == "toStringTag") return (isobj(self) && (self in TaBuf)) ? str(TaKind[self]) : U
    if (m == "buffer" || m == "byteLength" || m == "byteOffset" || m == "length") {
        if (!isobj(self) || !(self in TaBuf)) return fail("TypeError", "not a typed array")
        if (m == "buffer") return TaBuf[self]
        n = buffer_tlen(self)
        if (n < 0) return num(0)
        if (m == "byteLength") return num(n * TaSz[self])
        if (m == "byteOffset") return num(TaOff[self])
        return num(n)
    }
    if (m == "sort" || m == "toSorted") return buffer_tp_sort(m, self, argc, base)
    if (m == "every" || m == "some" || m == "forEach" || m == "find" || m == "findIndex" || m == "findLast" || m == "findLastIndex" || m == "map" || m == "filter" || m == "reduce" || m == "reduceRight") return buffer_tp_each(m, self, argc, base)
    if (m == "includes" || m == "indexOf" || m == "lastIndexOf" || m == "join" || m == "toLocaleString") return buffer_tp_search(m, self, argc, base)
    return buffer_tp_misc(m, self, argc, base)
}

function buffer_tp_each(m, self, argc, base,   len, fn, thisarg, k, i, v, r, res, cnt, id, acc, step, rev) {
    len = buffer_validate(self, 0); if (len < 0) return U
    fn = arg(base, argc, 1)
    if (!callable(fn)) return fail("TypeError", "callback is not a function")
    thisarg = arg(base, argc, 2)
    if (m == "reduce" || m == "reduceRight") {
        if (argc < 2 && len == 0) return fail("TypeError", "Reduce of empty array with no initial value")
        step = (m == "reduce") ? 1 : -1
        k = (m == "reduce") ? 0 : len - 1
        if (argc >= 2) acc = thisarg
        else { acc = buffer_elem(self, k); k += step }
        for (; k >= 0 && k < len; k += step) {
            acc = invoke(fn, U, 4, acc, buffer_elem(self, k), num(k), self)
            if (EX || FAULT) return U
        }
        return acc
    }
    if (m == "map") { res = buffer_tspecies(self, 1, 1, num(len)); if (EX || FAULT) return U }
    if (m == "filter") { id = ++BufCall; cnt = 0 }
    rev = (m == "findLast" || m == "findLastIndex")
    for (i = 0; i < len; i++) {
        k = rev ? len - 1 - i : i
        v = buffer_elem(self, k)
        r = invoke(fn, thisarg, 3, v, num(k), self)
        if (EX || FAULT) return U
        if (m == "map") { if (!buffer_setel(res, k, r)) return U; continue }
        r = truth(r)
        if (m == "every") { if (!r) return FALSE }
        else if (m == "some") { if (r) return TRUE }
        else if (m == "find" || m == "findLast") { if (r) return v }
        else if (m == "findIndex" || m == "findLastIndex") { if (r) return num(k) }
        else if (m == "filter") { if (r) BufLs[id, ++cnt] = v }
    }
    if (m == "every") return TRUE
    if (m == "some") return FALSE
    if (m == "map") return res
    if (m == "findIndex" || m == "findLastIndex") return num(-1)
    if (m == "filter") {
        res = buffer_tspecies(self, 1, 1, num(cnt)); if (EX || FAULT) return U
        for (k = 1; k <= cnt; k++) if (!buffer_setel(res, k - 1, BufLs[id, k])) return U
        return res
    }
    return U
}

function buffer_svz(a, b) { return equal(a, b) || (a == NAN && b == NAN) }

function buffer_tp_search(m, self, argc, base,   len, s, n, k, e, cur, sep, out, v, h, f, r, a) {
    len = buffer_validate(self, 0); if (len < 0) return U
    if (m == "join") {
        a = arg(base, argc, 1)
        sep = (a == U) ? "002c" : str_hex(tostr(a))
        if (EX || FAULT) return U
        out = ""
        for (k = 0; k < len; k++) {
            v = buffer_elem(self, k)
            h = (v == U) ? "" : str_hex(tostr(v))
            out = (k > 0) ? out sep h : h
        }
        return str16(out)
    }
    if (m == "toLocaleString") {
        out = ""
        for (k = 0; k < len; k++) {
            v = buffer_elem(self, k)
            h = ""
            if (v != U && v != NIL) {
                f = get(v, str("toLocaleString")); if (EX || FAULT) return U
                r = invoke(f, v, 0); if (EX || FAULT) return U
                h = str_hex(tostr(r)); if (EX || FAULT) return U
            }
            out = (k > 0) ? out "002c" h : h
        }
        return str16(out)
    }
    s = arg(base, argc, 1)
    if (len == 0) return m == "includes" ? FALSE : num(-1)
    if (m == "lastIndexOf") {
        n = (argc >= 2) ? buffer_int(arg(base, argc, 2)) : len - 1
        if (EX || FAULT) return U
        if (n <= -1e300) return num(-1)
        k = (n >= 0) ? buffer_min(n, len - 1) : len + n
        cur = buffer_tlen(self)
        for (; k >= 0; k--) if (k < cur && equal(s, buffer_tget(self, k))) return num(k)
        return num(-1)
    }
    n = buffer_int(arg(base, argc, 2)); if (EX || FAULT) return U
    if (n >= 1e300) return m == "includes" ? FALSE : num(-1)
    k = (n >= 0) ? n : buffer_max(len + n, 0)
    cur = buffer_tlen(self)
    if (m == "includes") {
        for (; k < len; k++) {
            e = (k < cur) ? buffer_tget(self, k) : U
            if (buffer_svz(s, e)) return TRUE
        }
        return FALSE
    }
    for (; k < len && k < cur; k++) if (equal(s, buffer_tget(self, k))) return num(k)
    return num(-1)
}

# Default sort order: true when x sorts strictly before y.
function buffer_dlt(x, y,   a, b) {
    if (T[x] == "bigint") return truth(big_binary("<", x, y))
    if (y == NAN) return x != NAN
    if (x == NAN || x == PINF || y == NINF) return 0
    if (y == PINF || x == NINF) return 1
    a = buffer_nv(x); b = buffer_nv(y)
    if (a < b) return 1
    if (a > b) return 0
    return x == NZERO && y != NZERO
}
# true when compare(y,x) < 0 (y strictly precedes x).
function buffer_less(cmp, y, x,   r, v) {
    if (cmp == U) return buffer_dlt(y, x)
    r = invoke(cmp, U, 2, y, x)
    if (EX || FAULT) return 0
    v = tonum(r)
    if (EX || FAULT) return 0
    if (v == NAN || v == PINF) return 0
    if (v == NINF) return 1
    return buffer_nv(v) < 0
}
# Stable bottom-up merge sort of BufSa[id,0..n-1].
function buffer_msort(id, n, cmp,   w, lo, mid, hi, a, b, k, i) {
    for (w = 1; w < n; w *= 2) {
        for (lo = 0; lo < n; lo += 2 * w) {
            mid = lo + w; hi = lo + 2 * w
            if (mid > n) mid = n
            if (hi > n) hi = n
            a = lo; b = mid; k = lo
            while (a < mid && b < hi) {
                if (buffer_less(cmp, BufSa[id, b], BufSa[id, a])) { BufSb[id, k] = BufSa[id, b]; b++ }
                else { BufSb[id, k] = BufSa[id, a]; a++ }
                k++
                if (EX || FAULT) return
            }
            while (a < mid) { BufSb[id, k] = BufSa[id, a]; a++; k++ }
            while (b < hi) { BufSb[id, k] = BufSa[id, b]; b++; k++ }
        }
        for (i = 0; i < n; i++) BufSa[id, i] = BufSb[id, i]
    }
}
function buffer_sort_count16(m, self, len,   code, d, off, k, r, b, lo, hi, i, cnt, tgt, td, to, nanN, key) {
    code = TaCd[self]; d = BufD[TaBuf[self]]; off = TaOff[self]
    for (r = 0; r < 65536; r++) BufC[r] = 0
    nanN = 0
    for (k = 0; k < len; k++) {
        lo = buffer_rb(d, off + 2 * k); hi = buffer_rb(d, off + 2 * k + 1)
        b = lo + hi * 256
        if (code == "f16") {
            if (int(b / 1024) % 32 == 31 && int(b % 1024) != 0) {
                BufNan[++nanN] = b; continue
            }
            if (b >= 32768) r = 65535 - b
            else r = b + 32768
        } else if (code == "i16") r = (b + 32768) % 65536
        else r = b
        BufC[r]++
    }
    if (m == "toSorted") {
        tgt = buffer_tsame(self, len); if (EX || FAULT) return U
    } else tgt = self
    td = BufD[TaBuf[tgt]]; to = TaOff[tgt]; k = 0
    for (r = 0; r < 65536 && k < len; r++) {
        cnt = BufC[r]; if (!cnt) continue
        if (code == "f16") b = r < 32768 ? 65535 - r : r - 32768
        else if (code == "i16") b = (r - 32768 + 65536) % 65536
        else b = r
        lo = b % 256; hi = int(b / 256)
        for (i = 0; i < cnt; i++) {
            buffer_wb(td, to + 2 * k, lo); buffer_wb(td, to + 2 * k + 1, hi); k++
        }
    }
    for (i = 1; i <= nanN; i++) {
        b = BufNan[i]; lo = b % 256; hi = int(b / 256)
        buffer_wb(td, to + 2 * k, lo); buffer_wb(td, to + 2 * k + 1, hi); k++
    }
    return tgt
}
function buffer_tp_sort(m, self, argc, base,   cmp, len, id, k, r) {
    cmp = arg(base, argc, 1)
    if (cmp != U && !callable(cmp)) return fail("TypeError", "comparator must be a function")
    len = buffer_validate(self, m == "sort"); if (len < 0) return U
    if (cmp == U && len >= 32768 && (TaCd[self] == "i16" || TaCd[self] == "u16" || TaCd[self] == "f16"))
        return buffer_sort_count16(m, self, len)
    id = ++BufCall
    for (k = 0; k < len; k++) BufSa[id, k] = buffer_tget(self, k)
    buffer_msort(id, len, cmp)
    if (EX || FAULT) return U
    if (m == "toSorted") {
        r = buffer_tsame(self, len); if (EX || FAULT) return U
    } else r = self
    for (k = 0; k < len; k++) if (k < buffer_tlen(r)) buffer_tset(r, k, BufSa[id, k])
    return r
}

# Ascending byte-by-byte copy (the order Test262 observes for overlapping slices).
function buffer_cpup(sd, si, dd, di, n,   i) {
    if (sd != dd) return buffer_cp(sd, si, dd, di, n)
    for (i = 0; i < n; i++) buffer_wb(dd, di + i, buffer_rb(sd, si + i))
}

function buffer_tp_misc(m, self, argc, base,   len, a, b, c, rel, k, fin, to, from, cnt, cur, sz, off, d, lim, fb, tb, cb, dir, n, v, res, i, start, nv, act, srcl, off2, r, eq, ids) {
    a = arg(base, argc, 1); b = arg(base, argc, 2); c = arg(base, argc, 3)
    if (m == "set") return buffer_tp_set(self, a, b)
    if (m == "subarray") {
        if (!isobj(self) || !(self in TaBuf)) return fail("TypeError", "not a typed array")
        srcl = buffer_tlen(self); if (srcl < 0) srcl = 0
        rel = buffer_int(a); if (EX || FAULT) return U
        start = buffer_rel(rel, srcl)
        off = TaOff[self] + start * TaSz[self]
        if (TaLen[self] < 0 && b == U) return buffer_tspecies(self, 0, 2, TaBuf[self], num(off))
        fin = (b == U) ? srcl : buffer_int(b)
        if (EX || FAULT) return U
        fin = buffer_rel(fin, srcl)
        return buffer_tspecies(self, 0, 3, TaBuf[self], num(off), num(buffer_max(fin - start, 0)))
    }
    len = buffer_validate(self, m == "copyWithin" || m == "fill" || m == "reverse"); if (len < 0) return U
    if (m == "at") {
        rel = buffer_int(a); if (EX || FAULT) return U
        k = rel >= 0 ? rel : len + rel
        return (k < 0 || k >= len) ? U : buffer_elem(self, k)
    }
    if (m == "entries" || m == "keys" || m == "values") return array_iterator(self, m)
    if (m == "copyWithin") {
        to = buffer_relarg(a, len, 0); if (EX || FAULT) return U
        from = buffer_relarg(b, len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(c, len, len); if (EX || FAULT) return U
        cnt = buffer_min(fin - from, len - to)
        if (cnt > 0) {
            cur = buffer_tlen(self)
            if (cur < 0) return fail("TypeError", "typed array is detached or out of bounds")
            cnt = buffer_min(cnt, buffer_min(cur - from, cur - to))
            if (cnt > 0) {
                sz = TaSz[self]; off = TaOff[self]
                buffer_mv(BufD[TaBuf[self]], off + from * sz, off + to * sz, cnt * sz)
            }
        }
        return self
    }
    if (m == "fill") {
        v = buffer_conv(self, a); if (EX || FAULT) return U
        k = buffer_relarg(b, len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(c, len, len); if (EX || FAULT) return U
        cur = buffer_tlen(self)
        if (cur < 0) return fail("TypeError", "typed array is detached or out of bounds")
        fin = buffer_min(fin, cur)
        if (k < fin) {
            sz = TaSz[self]; d = BufD[TaBuf[self]]; off = TaOff[self]
            buffer_enc(TaCd[self], sz, v)
            for (; k < fin; k++) buffer_store(d, off + k * sz, sz, 1)
        }
        return self
    }
    if (m == "reverse") {
        n = int(len / 2)
        for (i = 0; i < n; i++) {
            a = buffer_tget(self, i); b = buffer_tget(self, len - 1 - i)
            buffer_tset(self, i, b); buffer_tset(self, len - 1 - i, a)
        }
        return self
    }
    if (m == "slice") {
        k = buffer_relarg(a, len, 0); if (EX || FAULT) return U
        fin = buffer_relarg(b, len, len); if (EX || FAULT) return U
        cnt = buffer_max(fin - k, 0)
        res = buffer_tspecies(self, 1, 1, num(cnt)); if (EX || FAULT) return U
        if (cnt > 0) {
            cur = buffer_tlen(self)
            if (cur < 0) return fail("TypeError", "typed array is detached or out of bounds")
            fin = buffer_min(fin, cur)
            cnt = buffer_max(fin - k, 0)
            if (TaCd[self] == TaCd[res]) {
                sz = TaSz[self]
                n = buffer_min(cnt * sz, buffer_tlen(res) * sz)
                buffer_cpup(BufD[TaBuf[self]], TaOff[self] + k * sz, BufD[TaBuf[res]], TaOff[res], n)
            } else {
                n = 0
                for (; k < fin; k++) {
                    if (!buffer_setel(res, n, buffer_tget(self, k))) return U
                    n++
                }
            }
        }
        return res
    }
    if (m == "toReversed") {
        res = buffer_tsame(self, len); if (EX || FAULT) return U
        for (k = 0; k < len; k++) buffer_tset(res, k, buffer_tget(self, len - 1 - k))
        return res
    }
    if (m == "with") {
        rel = buffer_int(a); if (EX || FAULT) return U
        act = rel >= 0 ? rel : len + rel
        nv = buffer_conv(self, b); if (EX || FAULT) return U
        if (act < 0 || act >= buffer_tlen(self)) return fail("RangeError", "invalid typed array index")
        res = buffer_tsame(self, len); if (EX || FAULT) return U
        for (k = 0; k < len; k++) if (!buffer_setel(res, k, k == act ? nv : buffer_elem(self, k))) return U
        return res
    }
    return 0
}

function buffer_tp_set(self, src, offarg,   off, tl, sl, k, v, ids, i, eq, s, d) {
    if (!isobj(self) || !(self in TaBuf)) return fail("TypeError", "not a typed array")
    if (BufIm[TaBuf[self]]) return fail("TypeError", "ArrayBuffer is immutable")
    off = buffer_int(offarg); if (EX || FAULT) return U
    if (off < 0) return fail("RangeError", "offset is out of bounds")
    tl = buffer_tlen(self)
    if (tl < 0) return fail("TypeError", "typed array is detached or out of bounds")
    if (isobj(src) && (src in TaBuf)) {
        sl = buffer_tlen(src)
        if (sl < 0) return fail("TypeError", "source typed array is detached or out of bounds")
        if (TaBig[self] != TaBig[src]) return fail("TypeError", "cannot mix BigInt and other types")
        if (off >= 1e300 || sl + off > tl) return fail("RangeError", "offset is out of bounds")
        if (TaCd[self] == TaCd[src]) {
            buffer_mv2(BufD[TaBuf[src]], TaOff[src], BufD[TaBuf[self]], TaOff[self] + off * TaSz[self], sl * TaSz[self])
            return U
        }
        if (BufD[TaBuf[src]] == BufD[TaBuf[self]]) {
            ids = ++BufCall
            for (k = 0; k < sl; k++) BufSa[ids, k] = buffer_tget(src, k)
            for (k = 0; k < sl; k++) buffer_tset(self, off + k, BufSa[ids, k])
        } else for (k = 0; k < sl; k++) buffer_tset(self, off + k, buffer_tget(src, k))
        return U
    }
    s = box(src); if (EX || FAULT) return U
    sl = buffer_tolength(get(s, str("length"))); if (EX || FAULT) return U
    if (off >= 1e300 || sl + off > tl) return fail("RangeError", "offset is out of bounds")
    for (k = 0; k < sl; k++) {
        v = get(s, buffer_k(k)); if (EX || FAULT) return U
        if (!buffer_setel(self, off + k, v)) return U
    }
    return U
}
# Copy bytes between (possibly identical) blocks, preserving source bytes on overlap.
function buffer_mv2(sd, si, dd, di, n) {
    if (sd == dd) return buffer_mv(sd, si, di, n)
    return buffer_cp(sd, si, dd, di, n)
}

# ---------------------------------------------------------------- Uint8Array base64 / hex

# Decoder results: BufBy[1..BufBn] bytes, BufRd characters read, BufEr set on error.
function buffer_ws(u) { return u == 9 || u == 10 || u == 12 || u == 13 || u == 32 }
function buffer_cu(h, i) { return hexnum(substr(h, 4 * i - 3, 4)) }
function buffer_skipws(h, i, n) {
    while (i <= n && buffer_ws(buffer_cu(h, i))) i++
    return i
}
# DecodeBase64Chunk of BufCh[0..cl-1] (values 0..63), appended to BufBy.
function buffer_chunk(cl, extra,   v0, v1, v2, v3, b0, b1, b2) {
    v0 = BufCh[0]; v1 = BufCh[1]; v2 = cl > 2 ? BufCh[2] : 0; v3 = cl > 3 ? BufCh[3] : 0
    b0 = v0 * 4 + int(v1 / 16)
    b1 = (v1 % 16) * 16 + int(v2 / 4)
    b2 = (v2 % 4) * 64 + v3
    if (cl == 2) {
        if (extra && b1 != 0) return 0
        BufBy[++BufBn] = b0
    } else if (cl == 3) {
        if (extra && b2 != 0) return 0
        BufBy[++BufBn] = b0; BufBy[++BufBn] = b1
    } else { BufBy[++BufBn] = b0; BufBy[++BufBn] = b1; BufBy[++BufBn] = b2 }
    return 1
}
# FromBase64(string, alphabet, lastChunkHandling, maxLength).
function buffer_unb64(s, url, last, maxl,   h, n, i, cl, u, ch, p, rem) {
    h = str_hex(s); n = length(h) / 4
    BufBn = 0; BufRd = 0; BufEr = 0
    if (maxl == 0) return
    i = 1; cl = 0
    for (;;) {
        i = buffer_skipws(h, i, n)
        if (i > n) {
            if (cl > 0) {
                if (last == "stop-before-partial") return
                if (last == "loose") {
                    if (cl == 1) { BufEr = 1; return }
                    buffer_chunk(cl, 0)
                } else { BufEr = 1; return }
            }
            BufRd = n
            return
        }
        u = buffer_cu(h, i); i++
        if (u == 61) {
            if (cl < 2) { BufEr = 1; return }
            i = buffer_skipws(h, i, n)
            if (cl == 2) {
                if (i > n) {
                    if (last == "stop-before-partial") return
                    BufEr = 1; return
                }
                if (buffer_cu(h, i) == 61) i = buffer_skipws(h, i + 1, n)
            }
            if (i <= n) { BufEr = 1; return }
            if (!buffer_chunk(cl, last == "strict")) { BufEr = 1; return }
            BufRd = n
            return
        }
        ch = (u >= 1 && u < 128) ? sprintf("%c", u) : ""
        if (url) {
            if (ch == "+" || ch == "/") { BufEr = 1; return }
            if (ch == "-") ch = "+"
            else if (ch == "_") ch = "/"
        }
        p = (ch == "") ? 0 : index("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/", ch)
        if (!p) { BufEr = 1; return }
        rem = maxl - BufBn
        if ((rem == 1 && cl == 2) || (rem == 2 && cl == 3)) return
        BufCh[cl++] = p - 1
        if (cl == 4) {
            buffer_chunk(4, 0)
            cl = 0
            BufRd = i - 1
            if (BufBn == maxl) return
        }
    }
}
function buffer_hexval(u) {
    if (u >= 48 && u <= 57) return u - 48
    if (u >= 97 && u <= 102) return u - 87
    if (u >= 65 && u <= 70) return u - 55
    return -1
}
function buffer_unhex(s, maxl,   h, n, r, a, b) {
    h = str_hex(s); n = length(h) / 4
    BufBn = 0; BufRd = 0; BufEr = 0
    if (n % 2) { BufEr = 1; return }
    for (r = 0; r < n && BufBn < maxl; r += 2) {
        a = buffer_hexval(buffer_cu(h, r + 1)); b = buffer_hexval(buffer_cu(h, r + 2))
        if (a < 0 || b < 0) { BufEr = 1; return }
        BufBy[++BufBn] = a * 16 + b
        BufRd = r + 2
    }
}
# Reads alphabet / lastChunkHandling (or omitPadding) from an options value.
function buffer_b64opts(opts, withlast,   v) {
    BufAlpha = 0; BufLast = "loose"; BufOmit = 0
    if (opts != U && !isobj(opts)) { fail("TypeError", "options must be an object"); return 0 }
    if (opts == U) return 1
    v = get(opts, str("alphabet")); if (EX || FAULT) return 0
    if (v != U) {
        if (T[v] != "string" || (text(v) != "base64" && text(v) != "base64url")) { fail("TypeError", "invalid alphabet"); return 0 }
        BufAlpha = (text(v) == "base64url")
    }
    if (withlast) {
        v = get(opts, str("lastChunkHandling")); if (EX || FAULT) return 0
        if (v != U) {
            if (T[v] != "string" || (text(v) != "loose" && text(v) != "strict" && text(v) != "stop-before-partial")) { fail("TypeError", "invalid lastChunkHandling"); return 0 }
            BufLast = text(v)
        }
    } else {
        v = get(opts, str("omitPadding")); if (EX || FAULT) return 0
        BufOmit = truth(v)
    }
    return 1
}
function buffer_u8_call(m, self, argc, base,   s, o, i, n, len, d, off, res, out, b0, b1, b2, alpha, cur) {
    if (m == "fromBase64" || m == "fromHex") {
        s = arg(base, argc, 1)
        if (T[s] != "string") return fail("TypeError", "argument must be a string")
        if (m == "fromBase64") {
            if (!buffer_b64opts(arg(base, argc, 2), 1)) return U
            buffer_unb64(s, BufAlpha, BufLast, 9007199254740991)
        } else buffer_unhex(s, 9007199254740991)
        if (BufEr) return fail("SyntaxError", "invalid encoded string")
        o = buffer_ta_make("Uint8Array", ordinary_proto(0, "Uint8Array.prototype"))
        n = BufBn
        if (buffer_ta_alloc(o, n) == U) return U
        d = BufD[TaBuf[o]]
        for (i = 1; i <= n; i++) buffer_wb(d, i - 1, BufBy[i])
        return o
    }
    if (!isobj(self) || !(self in TaBuf) || TaKind[self] != "Uint8Array") return fail("TypeError", "not a Uint8Array")
    if (m == "setFromBase64" || m == "setFromHex") {
        if (BufIm[TaBuf[self]]) return fail("TypeError", "ArrayBuffer is immutable")
        s = arg(base, argc, 1)
        if (T[s] != "string") return fail("TypeError", "argument must be a string")
        if (m == "setFromBase64") { if (!buffer_b64opts(arg(base, argc, 2), 1)) return U }
        len = buffer_tlen(self)
        if (len < 0) return fail("TypeError", "typed array is detached or out of bounds")
        if (m == "setFromBase64") buffer_unb64(s, BufAlpha, BufLast, len)
        else buffer_unhex(s, len)
        d = BufD[TaBuf[self]]; off = TaOff[self]
        n = BufBn
        for (i = 1; i <= n; i++) buffer_wb(d, off + i - 1, BufBy[i])
        if (BufEr) return fail("SyntaxError", "invalid encoded string")
        res = obj(I[R, "Object.prototype"], "Object")
        define(res, str("read"), num(BufRd), "wec")
        define(res, str("written"), num(n), "wec")
        return res
    }
    # toBase64 / toHex
    if (m == "toBase64") { if (!buffer_b64opts(arg(base, argc, 1), 0)) return U }
    len = buffer_tlen(self)
    if (len < 0) return fail("TypeError", "typed array is detached or out of bounds")
    d = BufD[TaBuf[self]]; off = TaOff[self]
    out = ""
    if (m == "toHex") {
        for (i = 0; i < len; i++) {
            b0 = buffer_rb(d, off + i)
            out = out substr(BufHex, int(b0 / 16) + 1, 1) substr(BufHex, b0 % 16 + 1, 1)
        }
        return str(out)
    }
    alpha = BufAlpha ? "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_" : "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
    for (i = 0; i < len; i += 3) {
        b0 = buffer_rb(d, off + i)
        b1 = i + 1 < len ? buffer_rb(d, off + i + 1) : 0
        b2 = i + 2 < len ? buffer_rb(d, off + i + 2) : 0
        out = out substr(alpha, int(b0 / 4) + 1, 1) substr(alpha, (b0 % 4) * 16 + int(b1 / 16) + 1, 1)
        if (i + 1 < len) out = out substr(alpha, (b1 % 16) * 4 + int(b2 / 64) + 1, 1)
        else if (!BufOmit) out = out "="
        if (i + 2 < len) out = out substr(alpha, b2 % 64 + 1, 1)
        else if (!BufOmit) out = out "="
    }
    return str(out)
}

# ---------------------------------------------------------------- Atomics

# ValidateIntegerTypedArray: length or -1 (TypeError raised).
function buffer_at_validate(ta, waitable, wr,   len, c) {
    len = buffer_validate(ta, wr)
    if (len < 0) return -1
    c = TaCd[ta]
    if (waitable) {
        if (TaKind[ta] != "Int32Array" && TaKind[ta] != "BigInt64Array") { fail("TypeError", "typed array is not waitable"); return -1 }
    } else if (c == "f16" || c == "f32" || c == "f64" || c == "c8") { fail("TypeError", "typed array is not an integer array"); return -1 }
    return len
}
# ValidateAtomicAccess: element index or -1 (error raised).
function buffer_at_index(len, v,   i) {
    i = buffer_toindex(v)
    if (EX || FAULT) return -1
    if (i >= len) { fail("RangeError", "index out of range"); return -1 }
    return i
}
function buffer_at_reval(ta, i,   n) {
    n = buffer_tlen(ta)
    if (n < 0) { fail("TypeError", "typed array is detached or out of bounds"); return 0 }
    if (i >= n) { fail("RangeError", "index out of range"); return 0 }
    return 1
}
function buffer_bit(op, a, b,   r, mul, i, x, y, z) {
    r = 0; mul = 1
    for (i = 0; i < 8; i++) {
        x = a % 2; y = b % 2
        if (op == "and") z = x * y
        else if (op == "or") z = (x + y > 0) ? 1 : 0
        else z = (x + y) % 2
        r += z * mul; mul *= 2
        a = (a - x) / 2; b = (b - y) / 2
    }
    return r
}
# BufT = BufT op BufU over sz bytes (little-endian, wrapping).
function buffer_at_op(op, sz,   i, a, b, c, carry) {
    carry = 0
    for (i = 0; i < sz; i++) {
        a = BufT[i]; b = BufU[i]
        if (op == "add") { c = a + b + carry; carry = c >= 256 ? 1 : 0; BufT[i] = c % 256 }
        else if (op == "sub") { c = a - b - carry; carry = c < 0 ? 1 : 0; BufT[i] = c < 0 ? c + 256 : c }
        else if (op == "exchange") BufT[i] = b
        else BufT[i] = buffer_bit(op, a, b)
    }
}
# Convert an Atomics operand per element type (BigInt or integral Number id); U on throw.
function buffer_at_operand(ta, v,   x) {
    if (TaBig[ta]) return big_tobigint(v)
    x = buffer_int(v)
    if (EX || FAULT) return U
    return buffer_numid(x)
}

function buffer_at_call(m, argc, base,   ta, a2, a3, a4, len, i, sz, d, pos, code, v, e, old, k, eq, r, n, t) {
    ta = arg(base, argc, 1); a2 = arg(base, argc, 2); a3 = arg(base, argc, 3); a4 = arg(base, argc, 4)
    if (m == "isLockFree") {
        n = buffer_int(ta); if (EX || FAULT) return U
        return bool(n == 1 || n == 2 || n == 4 || n == 8)
    }
    if (m == "pause") {
        if (ta != U && (T[ta] != "number" || ta == NAN || ta == PINF || ta == NINF || buffer_nv(ta) % 1 != 0)) return fail("TypeError", "Atomics.pause argument must be an integral Number")
        return U
    }
    if (m == "notify") {
        len = buffer_at_validate(ta, 1, 0); if (len < 0) return U
        i = buffer_at_index(len, a2); if (i < 0) return U
        n = 1e300
        if (a3 != U) { n = buffer_int(a3); if (EX || FAULT) return U }
        if (!BufSh[TaBuf[ta]]) return num(0)
        return num(buffer_wake(BufD[TaBuf[ta]], TaOff[ta] + i * TaSz[ta], n))
    }
    if (m == "wait" || m == "waitAsync") return buffer_at_wait(m, ta, a2, a3, a4)
    len = buffer_at_validate(ta, 0, m != "load"); if (len < 0) return U
    i = buffer_at_index(len, a2); if (i < 0) return U
    sz = TaSz[ta]; code = TaCd[ta]
    if (m == "load") {
        if (!buffer_at_reval(ta, i)) return U
        return buffer_tget(ta, i)
    }
    v = buffer_at_operand(ta, a3); if (EX || FAULT) return U
    if (m == "compareExchange") {
        e = v
        v = buffer_at_operand(ta, a4); if (EX || FAULT) return U
    }
    if (!buffer_at_reval(ta, i)) return U
    d = BufD[TaBuf[ta]]; pos = TaOff[ta] + i * sz
    if (m == "store") {
        buffer_tset(ta, i, v)
        return v
    }
    if (m == "compareExchange") {
        buffer_enc(code, sz, e)
        for (k = 0; k < sz; k++) BufV[k] = BufT[k]
        buffer_enc(code, sz, v)
        for (k = 0; k < sz; k++) BufU[k] = BufT[k]
        buffer_load(d, pos, sz, 1)
        old = buffer_dec(code, sz)
        eq = 1
        for (k = 0; k < sz; k++) if (BufT[k] != BufV[k]) eq = 0
        if (eq) {
            for (k = 0; k < sz; k++) BufT[k] = BufU[k]
            buffer_store(d, pos, sz, 1)
        }
        return old
    }
    buffer_enc(code, sz, v)
    for (k = 0; k < sz; k++) BufU[k] = BufT[k]
    buffer_load(d, pos, sz, 1)
    old = buffer_dec(code, sz)
    buffer_at_op(m, sz)
    buffer_store(d, pos, sz, 1)
    return old
}

# Atomics.wait / waitAsync for a single agent: nobody else can notify.
function buffer_at_wait(m, ta, idx, val, timeout,   len, i, v, q, t, sz, code, k, eq, d, pos, res) {
    len = buffer_at_validate(ta, 1, 0); if (len < 0) return U
    if (!BufSh[TaBuf[ta]]) return fail("TypeError", "typed array is not backed by a SharedArrayBuffer")
    i = buffer_at_index(len, idx); if (i < 0) return U
    sz = TaSz[ta]; code = TaCd[ta]
    v = TaBig[ta] ? big_tobigint(val) : tonum(val)
    if (EX || FAULT) return U
    q = tonum(timeout); if (EX || FAULT) return U
    t = (q == NAN || q == PINF) ? 1e300 : (q == NINF ? 0 : buffer_max(buffer_nv(q), 0))
    if (m == "wait" && CanBlock != "" && CanBlock == 0) return fail("TypeError", "Atomics.wait cannot block in this agent")
    buffer_enc(code, sz, v)
    for (k = 0; k < sz; k++) BufV[k] = BufT[k]
    buffer_load(BufD[TaBuf[ta]], TaOff[ta] + i * sz, sz, 1)
    eq = 1
    for (k = 0; k < sz; k++) if (BufT[k] != BufV[k]) eq = 0
    if (m == "wait") {
        if (!eq) return str("not-equal")
        if (t >= 1e300) return unsupported("Atomics.wait with infinite timeout can never be woken")
        if (t > 0) host_request("SLEEP\t" sprintf("%.0f", t))
        return str("timed-out")
    }
    res = obj(I[R, "Object.prototype"], "Object")
    if (!eq || t == 0) {
        define(res, str("async"), FALSE, "wec")
        define(res, str("value"), str(eq ? "timed-out" : "not-equal"), "wec")
        return res
    }
    BufWn++
    BufWd[BufWn] = BufD[TaBuf[ta]]; BufWp[BufWn] = TaOff[ta] + i * sz
    BufWpr[BufWn] = promise_new(); BufWal[BufWn] = 1
    BufWdl[BufWn] = (t >= 1e300) ? -1 : buffer_now() + t
    define(res, str("async"), TRUE, "wec")
    define(res, str("value"), BufWpr[BufWn], "wec")
    return res
}

function buffer_now() { return host_request("MONO") / 1000000 }
# Resolve up to n pending waitAsync waiters at (data block d, byte pos) with "ok".
function buffer_wake(d, pos, n,   i, w) {
    for (i = 1; i <= BufWn && w < n; i++) {
        if (BufWal[i] && BufWd[i] == d && BufWp[i] == pos) {
            BufWal[i] = 0
            promise_settle(BufWpr[i], 0, str("ok"))
            w++
        }
    }
    return w + 0
}
# Event-loop idle hook: when no jobs remain, fire the earliest waitAsync timeout.
# Returns 1 if a waiter timed out (caller drains jobs and calls again), else 0.
function buffer_idle(   i, best, wait) {
    best = 0
    for (i = 1; i <= BufWn; i++)
        if (BufWal[i] && BufWdl[i] >= 0 && (!best || BufWdl[i] < BufWdl[best])) best = i
    if (!best) return 0
    wait = BufWdl[best] - buffer_now()
    if (wait > 0) host_request("SLEEP\t" sprintf("%.0f", wait + 0.5))
    BufWal[best] = 0
    promise_settle(BufWpr[best], 0, str("timed-out"))
    return 1
}
