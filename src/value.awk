# value.awk: JS primitive values, interning, coercions and operators.
# Strings are UTF-16 code units, four lowercase hex digits per unit, in H[id].
# Numbers keep the native double in N[id]; NaN/Infinity/-0 are fixed ids.
# BigInt ids are owned by the big_* routines; objects/symbols by other files.
# Private state is prefixed v_.  Global ids: NID counter, T[id] type tag.

function alloc(type) {
  NID++
  T[NID] = type
  return NID
}

function bool(c) { return c ? TRUE : FALSE }

function init_values(   i, h, w, n, a) {
  NID = 0
  U = alloc("undefined"); NIL = alloc("null")
  TRUE = alloc("boolean"); FALSE = alloc("boolean")
  NAN = alloc("number"); PINF = alloc("number"); NINF = alloc("number"); NZERO = alloc("number")
  v_max = 1.7976931348623157e308
  v_inf = v_max * 10
  v_zero = alloc("number"); v_one = alloc("number")
  N[PINF] = v_inf; N[NINF] = -v_inf; N[NAN] = v_inf - v_inf
  i = 0
  N[v_zero] = i; N[NZERO] = -i; N[v_one] = 1
  v_numc[65536] = v_zero; v_numc[65537] = v_one
  for (i = 0; i < 256; i++) {
    h = sprintf("%c", i)
    v_chr[i] = h
    v_ord[h] = i
    v_u16h[i] = sprintf("%04x", i)
  }
  v_hexv["0"] = 0; v_hexv["1"] = 1; v_hexv["2"] = 2; v_hexv["3"] = 3; v_hexv["4"] = 4
  v_hexv["5"] = 5; v_hexv["6"] = 6; v_hexv["7"] = 7; v_hexv["8"] = 8; v_hexv["9"] = 9
  v_hexv["a"] = 10; v_hexv["b"] = 11; v_hexv["c"] = 12; v_hexv["d"] = 13; v_hexv["e"] = 14; v_hexv["f"] = 15
  v_hexv["A"] = 10; v_hexv["B"] = 11; v_hexv["C"] = 12; v_hexv["D"] = 13; v_hexv["E"] = 14; v_hexv["F"] = 15
  n = split("0009 000a 000b 000c 000d 0020 00a0 1680 2000 2001 2002 2003 2004 2005 2006 2007 2008 2009 200a 2028 2029 202f 205f 3000 feff", w, " ")
  for (i = 1; i <= n; i++) v_ws[w[i]] = 1
  v_bwready = 0
  v_empty = str16("")
}

# ---------- strings and encodings ----------

# Compact strings: a large string formed from consecutive code point runs is kept
# as inclusive runs instead of materializing millions of UTF-16 hex digits.  The
# ordinary H[id] representation is materialized only when a consumer needs it.
function str_hex(id,   i, j, n, lo, hi, cp, out, chunk, k) {
  if (!(id in Comp)) return H[id]
  if (Hmat[id]) return H[id]
  out = ""
  chunk = ""
  k = 0
  n = SegN[id]
  for (i = 1; i <= n; i++) {
    lo = SegLo[id, i]
    hi = SegHi[id, i]
    for (cp = lo; cp <= hi; cp++) {
      if (cp < 65536) chunk = chunk sprintf("%04x", cp)
      else {
        j = cp - 65536
        chunk = chunk sprintf("%04x%04x", 55296 + int(j / 1024), 56320 + j % 1024)
      }
      k++
      if (k >= 1024) { out = out chunk; chunk = ""; k = 0 }
    }
  }
  H[id] = out chunk
  Hmat[id] = 1
  return H[id]
}

function str_compact_make(nr, total,   id, i) {
  if (total == 0) return v_empty
  if (total < 256) return str16(str_compact_hex(nr))
  id = alloc("string")
  Comp[id] = 1
  SegN[id] = nr
  for (i = 1; i <= nr; i++) {
    SegLo[id, i] = v_rlo[i]
    SegHi[id, i] = v_rhi[i]
  }
  return id
}

function str_compact_hex(nr,   i, cp, hi, out) {
  out = ""
  for (i = 1; i <= nr; i++) {
    hi = v_rhi[i]
    for (cp = v_rlo[i]; cp <= hi; cp++) {
      if (cp < 65536) out = out sprintf("%04x", cp)
      else out = out sprintf("%04x%04x", 55296 + int((cp - 65536) / 1024), 56320 + (cp - 65536) % 1024)
    }
  }
  return out
}

function str_compact_convert(id,   h, n, i, u, lo, cp, nr, total) {
  if (id in Comp) return id
  h = H[id]
  n = length(h) / 4
  if (n > 4096 || n == 0) return 0
  nr = 0
  i = 1
  while (i <= n) {
    u = v_unit(substr(h, i * 4 - 3, 4))
    cp = u
    if (u >= 55296 && u < 56320 && i < n) {
      lo = v_unit(substr(h, (i + 1) * 4 - 3, 4))
      if (lo >= 56320 && lo < 57344) { cp = 65536 + (u - 55296) * 1024 + (lo - 56320); i++ }
    }
    if (nr > 0 && cp == v_rhi[nr] + 1) v_rhi[nr] = cp
    else { v_rlo[++nr] = cp; v_rhi[nr] = cp }
    total++
    i++
  }
  id = alloc("string")
  Comp[id] = 1
  SegN[id] = nr
  for (i = 1; i <= nr; i++) { SegLo[id, i] = v_rlo[i]; SegHi[id, i] = v_rhi[i] }
  return id
}

function str_compact_add(a, b,   id, i, n, lo, hi, plo, phi) {
  id = alloc("string")
  Comp[id] = 1
  n = 0
  plo = -1
  phi = -2
  for (i = 1; i <= SegN[a]; i++) {
    lo = SegLo[a, i]; hi = SegHi[a, i]
    if (n > 0 && lo == phi + 1) { phi = hi; SegHi[id, n] = hi }
    else { n++; SegLo[id, n] = lo; SegHi[id, n] = hi; plo = lo; phi = hi }
  }
  for (i = 1; i <= SegN[b]; i++) {
    lo = SegLo[b, i]; hi = SegHi[b, i]
    if (n > 0 && lo == phi + 1) { phi = hi; SegHi[id, n] = hi }
    else { n++; SegLo[id, n] = lo; SegHi[id, n] = hi; plo = lo; phi = hi }
  }
  SegN[id] = n
  return id
}

# ASCII "lo-hi,lo-hi" runs of a compact string, for the regexp range scanner.
function cp_ranges(id,   i, n, lo, hi, out, plo, phi) {
  if (!(id in Comp)) return ""
  n = SegN[id]
  if (n <= 0) return ""
  out = ""
  for (i = 1; i <= n; i++) {
    lo = SegLo[id, i]; hi = SegHi[id, i]
    if (i > 1 && lo == phi + 1) phi = hi
    else {
      if (i > 1) { if (out != "") out = out ","; out = out plo "-" phi }
      plo = lo; phi = hi
    }
  }
  return out == "" ? plo "-" phi : out "," plo "-" phi
}

# Value of a 4-hex-digit code unit string.
function v_unit(s,   u) {
    if (s in v_uc) return v_uc[s]
    u = ((v_hexv[substr(s, 1, 1)] * 16 + v_hexv[substr(s, 2, 1)]) * 16 + v_hexv[substr(s, 3, 1)]) * 16 + v_hexv[substr(s, 4, 1)]
    v_uc[s] = u
    return u
}
function v_hex4(x) {
    if (!(x in v_h4)) v_h4[x] = sprintf("%04x", x)
    return v_h4[x]
}

# Raw (WTF-8 tolerant) bytes -> hex UTF-16 units.  Invalid bytes become U+FFFD.
function v_re_esc(c) {
  if (index(".[]()*+?{}|^$\\", c)) return "\\" c
  return c
}
function utf16(b,   n, i, k, b1, b2, b3, cp, out, c, rest, cnt) {
  n = length(b)
  out = ""
  i = 1
  while (i <= n) {
    k = v_ord[substr(b, i, 1)]
    if (k < 128 && n - i > 65536) {
      c = substr(b, i, 1)
      if (match(substr(b, i, 4096), "^" v_re_esc(c) "+") && RLENGTH == 4096) {
        rest = substr(b, i)
        match(rest, "^" v_re_esc(c) "+")
        cnt = RLENGTH
        out = out v_rep(v_u16h[k], cnt)
        i += cnt
        continue
      }
    }
    if (k < 128) { out = out v_u16h[k]; i++; continue }
    cp = -1
    if (k >= 194 && k <= 223 && i + 1 <= n) {
      b1 = v_ord[substr(b, i + 1, 1)]
      if (b1 >= 128 && b1 < 192) { cp = (k - 192) * 64 + b1 - 128; i += 2 }
      else i++
    } else if (k >= 224 && k <= 239 && i + 2 <= n) {
      b1 = v_ord[substr(b, i + 1, 1)]; b2 = v_ord[substr(b, i + 2, 1)]
      if (b1 >= 128 && b1 < 192 && b2 >= 128 && b2 < 192 && (k != 224 || b1 >= 160)) {
        cp = ((k - 224) * 64 + b1 - 128) * 64 + b2 - 128
        i += 3
      } else i++
    } else if (k >= 240 && k <= 244 && i + 3 <= n) {
      b1 = v_ord[substr(b, i + 1, 1)]; b2 = v_ord[substr(b, i + 2, 1)]; b3 = v_ord[substr(b, i + 3, 1)]
      if (b1 >= 128 && b1 < 192 && b2 >= 128 && b2 < 192 && b3 >= 128 && b3 < 192 && (k != 240 || b1 >= 144) && (k != 244 || b1 < 144)) {
        cp = (((k - 240) * 64 + b1 - 128) * 64 + b2 - 128) * 64 + b3 - 128
        i += 4
      } else i++
    } else i++
    if (cp < 0) cp = 65533
    if (cp < 65536) out = out sprintf("%04x", cp)
    else {
      cp -= 65536
      out = out sprintf("%04x%04x", 55296 + int(cp / 1024), 56320 + cp % 1024)
    }
  }
  return out
}

# Hex UTF-16 units -> raw bytes (lone surrogates as 3-byte WTF-8).
function utf8(h,   n, i, u, lo, cp, out, unit, tail, cnt, ch, pc, parts, k, j, m, res) {
  n = length(h)
  out = ""; i = 1; pc = 0; parts = 0
  while (i <= n) {
    if (n - i > 65536) {
      unit = substr(h, i, 4)
      if (match(substr(h, i, 4096), "^(" unit ")+") && RLENGTH == 4096) {
        tail = substr(h, i)
        match(tail, "^(" unit ")+")
        cnt = RLENGTH / 4
        u = v_unit(unit)
        if (u < 128) ch = v_chr[u]
        else if (u < 2048) ch = v_chr[192 + int(u / 64)] v_chr[128 + u % 64]
        else ch = v_chr[224 + int(u / 4096)] v_chr[128 + int(u / 64) % 64] v_chr[128 + u % 64]
        out = out v_rep(ch, cnt)
        V8A[++parts] = out; out = ""; pc = 0
        i += RLENGTH
        continue
      }
    }
    u = v_unit(substr(h, i, 4))
    if (u < 128) out = out v_chr[u]
    else if (u < 2048) out = out v_chr[192 + int(u / 64)] v_chr[128 + u % 64]
    else if (u >= 55296 && u < 56320 && i + 4 <= n) {
      lo = v_unit(substr(h, i + 4, 4))
      if (lo >= 56320 && lo < 57344) {
        cp = 65536 + (u - 55296) * 1024 + (lo - 56320)
        out = out v_chr[240 + int(cp / 262144)] v_chr[128 + int(cp / 4096) % 64] v_chr[128 + int(cp / 64) % 64] v_chr[128 + cp % 64]
        i += 8; pc++
        if (pc >= 64) { V8A[++parts] = out; out = ""; pc = 0 }
        continue
      }
      out = out v_chr[224 + int(u / 4096)] v_chr[128 + int(u / 64) % 64] v_chr[128 + u % 64]
    } else {
      out = out v_chr[224 + int(u / 4096)] v_chr[128 + int(u / 64) % 64] v_chr[128 + u % 64]
    }
    i += 4; pc++
    if (pc >= 64) { V8A[++parts] = out; out = ""; pc = 0 }
  }
  if (out != "") V8A[++parts] = out
  if (!parts) return ""
  while (parts > 1) {
    m = 0
    for (j = 1; j <= parts; j += 2) {
      if (j + 1 <= parts) V8B[++m] = V8A[j] V8A[j + 1]
      else V8B[++m] = V8A[j]
    }
    for (j = 1; j <= m; j++) V8A[j] = V8B[j]
    parts = m
  }
  res = V8A[1]
  for (j = 1; j <= 128; j++) { if (!(j in V8A)) break; delete V8A[j]; delete V8B[j] }
  return res
}

# Interned string from hex UTF-16 units.
function str16(h,   id) {
  if (length(h) > 1048576) { id = alloc("string"); H[id] = h; return id }
  if (h in v_s16) return v_s16[h]
  id = alloc("string")
  H[id] = h
  v_s16[h] = id
  return id
}

# Interned string from raw UTF-8 bytes.
function str(b,   id) {
  if (b in v_su) return v_su[b]
  id = str16(utf16(b))
  v_su[b] = id
  return id
}

# Raw UTF-8 bytes of a string value.
function text(id) {
  if (!(id in v_text)) v_text[id] = utf8(str_hex(id))
  return v_text[id]
}

# String helpers (0-based code unit indices).
function str_len(id,   i, n, lo, hi, u) {
  if (id in Comp) {
    n = SegN[id]; u = 0
    for (i = 1; i <= n; i++) {
      lo = SegLo[id, i]; hi = SegHi[id, i]
      u += hi - lo + 1
      if (hi >= 65536) u += hi - (lo > 65536 ? lo : 65536) + 1
    }
    return u
  }
  return length(H[id]) / 4
}
function str_unit(id, i) { return v_unit(substr(str_hex(id), i * 4 + 1, 4)) }
function str_chr(u) { return str16(sprintf("%04x", u)) }
function str_fromcp(cp) {
  if (cp < 65536) return str16(sprintf("%04x", cp))
  cp -= 65536
  return str16(sprintf("%04x%04x", 55296 + int(cp / 1024), 56320 + cp % 1024))
}
# Code point starting at unit i (combines valid surrogate pairs).
function str_cp(id, i,   u, lo) {
  u = str_unit(id, i)
  if (u >= 55296 && u < 56320 && i + 1 < str_len(id)) {
    lo = str_unit(id, i + 1)
    if (lo >= 56320 && lo < 57344) return 65536 + (u - 55296) * 1024 + (lo - 56320)
  }
  return u
}
function str_cat(a, b) {
  if (!(a in Comp) && H[a] == "") return b
  if (!(b in Comp) && H[b] == "") return a
  if ((a in Comp) || (b in Comp)) {
    ca = (a in Comp) ? a : str_compact_convert(a)
    cb = (b in Comp) ? b : str_compact_convert(b)
    if (ca && cb) return str_compact_add(ca, cb)
  }
  return str16(str_hex(a) str_hex(b))
}
function str_slice(id, from, to) {
  if (from <= 0 && to >= str_len(id)) return id
  if (to <= from) return v_empty
  return str16(substr(str_hex(id), from * 4 + 1, (to - from) * 4))
}
# Trim JS whitespace/line terminators: mode "start", "end" or "both".
function str_trim(id, mode,   h, a, b) {
  h = str_hex(id)
  a = 1
  b = length(h)
  if (mode != "end") while (a <= b && (substr(h, a, 4) in v_ws)) a += 4
  if (mode != "start") while (b >= a && (substr(h, b - 3, 4) in v_ws)) b -= 4
  if (a == 1 && b == length(h)) return id
  return str16(substr(h, a, b - a + 1))
}

# ---------- numbers ----------

# JS number id for a native finite/special double.
function num(x,   k, id) {
  if (x != x) return NAN
  if (x > v_max) return PINF
  if (x < -v_max) return NINF
  if (x == 0) {
    # mawk compares NaN equal to everything, so tell the zeros from NaN by text.
    k = sprintf("%g", x)
    if (k == "0") return v_zero
    return (k == "-0") ? NZERO : NAN
  }
  if (x == int(x)) {
    if (x >= -1048576 && x < 1048576) {
      k = x + 1048576
      if (k in v_numc) return v_numc[k]
      id = alloc("number"); N[id] = x; v_numc[k] = id
      return id
    }
  }
  k = int(x % 65521)
  if (k < 0) k = -k
  if ((k in NumCacheVal) && N[NumCacheVal[k]] == x) return NumCacheVal[k]
  id = alloc("number")
  N[id] = x
  NumCacheVal[k] = id
  return id
}

# StringToNumber on trimmed raw ASCII text.
function num_parse(raw,   c, rest, x, neg) {
  if (raw == "") return v_zero
  c = substr(raw, 1, 1)
  if (c == "0" && length(raw) > 2) {
    rest = substr(raw, 3)
    c = substr(raw, 2, 1)
    if (c == "x" || c == "X") return rest ~ /^[0-9a-fA-F]+$/ ? num(num_radixval(rest, 16)) : NAN
    if (c == "o" || c == "O") return rest ~ /^[0-7]+$/ ? num(num_radixval(rest, 8)) : NAN
    if (c == "b" || c == "B") return rest ~ /^[01]+$/ ? num(num_radixval(rest, 2)) : NAN
  }
  neg = 0
  rest = raw
  if (c == "+" || c == "-") { neg = (c == "-"); rest = substr(raw, 2) }
  if (rest == "Infinity") return neg ? NINF : PINF
  if (rest !~ /^([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?$/) return NAN
  x = rest + 0
  if (x == 0) return neg ? NZERO : v_zero
  return num(neg ? -x : x)
}

# StringToNumber on a JS string value.
function v_strnum(s,   t) {
  if (s in v_snum) return v_snum[s]
  t = str_trim(s, "both")
  t = num_parse(utf8(str_hex(t)))
  v_snum[s] = t
  return t
}

function v_isneg_id(id) { return id == NZERO || N[id] < 0 }

# ---------- conversions ----------

function v_isobj(id,   t) { t = T[id]; return t == "object" || t == "function" }

function v_err() { return EX || FAULT }

function truth(a,   t) {
  t = T[a]
  if (t == "boolean") return a == TRUE
  if (t == "string") return str_len(a) != 0
  if (t == "number") return a != NAN && N[a] != 0
  if (t == "undefined" || t == "null") return 0
  if (t == "bigint") return big_text(a) != "0"
  return 1
}

function tostr(a,   t, p) {
  t = T[a]
  if (t == "string") return a
  if (t == "number") {
    if (a == NAN) return str("NaN")
    if (!(a in v_nstr)) v_nstr[a] = str(numstr(N[a]))
    return v_nstr[a]
  }
  if (t == "undefined") return str("undefined")
  if (t == "null") return str("null")
  if (t == "boolean") return a == TRUE ? str("true") : str("false")
  if (t == "bigint") return str(big_text(a))
  if (t == "symbol") return fail("TypeError", "Cannot convert a Symbol value to a string")
  p = primitive(a, "string")
  if (v_err()) return U
  return tostr(p)
}

function tonum(a,   t, p) {
  t = T[a]
  if (t == "number") return a
  if (t == "undefined") return NAN
  if (t == "null") return v_zero
  if (t == "boolean") return a == TRUE ? v_one : v_zero
  if (t == "string") return v_strnum(a)
  if (t == "symbol") return fail("TypeError", "Cannot convert a Symbol value to a number")
  if (t == "bigint") return fail("TypeError", "Cannot convert a BigInt value to a number")
  p = primitive(a, "number")
  if (v_err()) return U
  return tonum(p)
}

# ToNumeric: a Number id or a BigInt id.
function tonumeric(a,   p) {
  p = a
  if (v_isobj(a)) {
    p = primitive(a, "number")
    if (v_err()) return U
  }
  if (T[p] == "bigint") return p
  return tonum(p)
}

function tokey(a,   p, k) {
  if (T[a] == "string") {
    if (!(a in Comp)) return a
    if (a in CompNorm) return CompNorm[a]
    k = str16(str_hex(a)); CompNorm[a] = k
    return k
  }
  if (T[a] == "symbol") return a
  if (v_isobj(a)) {
    p = primitive(a, "string")
    if (v_err()) return U
    if (T[p] == "symbol") return p
    return tostr(p)
  }
  return tostr(a)
}

# Native integer conversions (n is a native double).
function v_toint(n,   m) {
  if (n > v_max || n < -v_max) return 0
  m = int(n)
  return m == 0 ? 0 : m
}
function v_touint32(n,   m) {
  m = v_toint(n) % 4294967296
  if (m < 0) m += 4294967296
  return m
}
function v_toint32(n,   m) {
  m = v_touint32(n)
  return m >= 2147483648 ? m - 4294967296 : m
}

# 32-bit unsigned bitwise op ("&", "|", "^") using nibble tables.
function v_bw(op, a, b,   i, x, y, r, m, k) {
  if (!v_bwready) {
    for (x = 0; x < 16; x++) for (y = 0; y < 16; y++) {
      v_nand[x * 16 + y] = 0; v_nor[x * 16 + y] = 0; v_nxor[x * 16 + y] = 0
      for (k = 0; k < 4; k++) {
        i = int(x / 2 ^ k) % 2; r = int(y / 2 ^ k) % 2
        if (i && r) v_nand[x * 16 + y] += 2 ^ k
        if (i || r) v_nor[x * 16 + y] += 2 ^ k
        if (i != r) v_nxor[x * 16 + y] += 2 ^ k
      }
    }
    v_bwready = 1
  }
  r = 0; m = 1
  for (i = 0; i < 8; i++) {
    x = a % 16; y = b % 16
    a = (a - x) / 16; b = (b - y) / 16
    k = x * 16 + y
    if (op == "&") r += v_nand[k] * m
    else if (op == "|") r += v_nor[k] * m
    else r += v_nxor[k] * m
    m *= 16
  }
  return r
}

# ---------- equality ----------

# Number equality on ids (mawk's NaN compares equal to everything).
function v_numeq(a, b) { return a != NAN && b != NAN && N[a] == N[b] }

function equal(a, b,   t) {
  if (a == b) return a != NAN
  t = T[a]
  if (t != T[b]) return 0
  if (t == "number") return v_numeq(a, b)
  if (t == "bigint") return big_binary("==", a, b) == TRUE
  if (t == "string") return str_hex(a) == str_hex(b)
  return 0
}

function same(a, b,   t) {
  if (a == b) return 1
  t = T[a]
  if (t != T[b]) return 0
  if (t == "number") {
    if (a == NAN || b == NAN) return 0
    if (N[a] != N[b]) return 0
    if (N[a] == 0) return 0
    return 1
  }
  if (t == "bigint") return big_binary("==", a, b) == TRUE
  if (t == "string") return str_hex(a) == str_hex(b)
  return 0
}

# StringToBigInt: id or 0.
function v_strbig(s,   t) {
  t = utf8(str_hex(str_trim(s, "both")))
  if (t == "") return big_parse("0")
  return big_parse(t)
}

# IsLooselyEqual.
function v_loose(a, b,   ta, tb, n, p) {
  ta = T[a]; tb = T[b]
  if (ta == "function") ta = "object"
  if (tb == "function") tb = "object"
  if (ta == tb) return equal(a, b) || (ta == "object" && a == b)
  if ((ta == "undefined" || ta == "null") && (tb == "undefined" || tb == "null")) return 1
  if (ta == "undefined" || ta == "null" || tb == "undefined" || tb == "null") return 0
  if (ta == "number" && tb == "string") return v_numeq(a, v_strnum(b))
  if (ta == "string" && tb == "number") return v_numeq(v_strnum(a), b)
  if (ta == "bigint" && tb == "string") { n = v_strbig(b); return n != 0 && big_binary("==", a, n) == TRUE }
  if (ta == "string" && tb == "bigint") return v_loose(b, a)
  if (ta == "boolean") return v_loose(a == TRUE ? v_one : v_zero, b)
  if (tb == "boolean") return v_loose(a, b == TRUE ? v_one : v_zero)
  if (ta == "object" && tb != "object") {
    p = primitive(a, "default")
    if (v_err()) return 0
    return v_loose(p, b)
  }
  if (tb == "object" && ta != "object") {
    p = primitive(b, "default")
    if (v_err()) return 0
    return v_loose(a, p)
  }
  if ((ta == "bigint" && tb == "number") || (ta == "number" && tb == "bigint")) {
    if (ta == "number") { n = a; a = b; b = n }
    if (b == NAN || b == PINF || b == NINF || N[b] != int(N[b])) return 0
    return big_binary("==", a, b) == TRUE
  }
  return 0
}

# ---------- relational ----------

# IsLessThan on primitives: 1 true, 0 false, -1 undefined.
function v_lt(x, y,   tx, ty, n) {
  tx = T[x]; ty = T[y]
  if (tx == "string" && ty == "string") return (str_hex(x) "") < (str_hex(y) "") ? 1 : 0
  if (tx == "bigint" && ty == "string") {
    n = v_strbig(y)
    if (n == 0) return -1
    return big_binary("<", x, n) == TRUE ? 1 : 0
  }
  if (tx == "string" && ty == "bigint") {
    n = v_strbig(x)
    if (n == 0) return -1
    return big_binary("<", n, y) == TRUE ? 1 : 0
  }
  x = tonumeric(x)
  if (v_err()) return -1
  y = tonumeric(y)
  if (v_err()) return -1
  tx = T[x]; ty = T[y]
  if (tx == "number" && ty == "number") {
    if (x == NAN || y == NAN) return -1
    return N[x] < N[y] ? 1 : 0
  }
  if (tx == "bigint" && ty == "bigint") return big_binary("<", x, y) == TRUE ? 1 : 0
  if (tx == "bigint") {
    if (y == NAN) return -1
    if (y == PINF) return 1
    if (y == NINF) return 0
    return big_binary("<", x, y) == TRUE ? 1 : 0
  }
  if (x == NAN) return -1
  if (x == PINF) return 0
  if (x == NINF) return 1
  return big_binary("<", x, y) == TRUE ? 1 : 0
}

# ---------- arithmetic on Number ids ----------

function v_pow(a, b,   x, y, p, h, odd) {
  if (b == NAN) return NAN
  if (b == v_zero || b == NZERO) return v_one
  if (a == NAN) return NAN
  x = N[a]; y = N[b]
  if ((b == PINF || b == NINF) && (x == 1 || x == -1)) return NAN
  if (x == 0 && y < 0) {
    odd = (y == int(y) && y > -9007199254740992 && y % 2 != 0)
    return (odd && a == NZERO) ? NINF : PINF
  }
  if (y < 0 && y == int(y) && y > -4294967296 && a != NINF && a != PINF) {
    p = x ^ (-y)
    if (p > v_max || p < -v_max) {
      h = int(-y / 2)
      return num((1 / (x ^ h)) / (x ^ (-y - h)))
    }
    return num(1 / p)
  }
  return num(x ^ y)
}

# Value of a Number id for 32-bit integer conversion (NaN -> 0).
function v_ni(a) { return a == NAN ? 0 : N[a] }

function v_arith(op, a, b,   x, y) {
  if (op == "<<" || op == ">>" || op == ">>>" || op == "&" || op == "|" || op == "^") {
    x = v_ni(a); y = v_ni(b)
    if (op == "<<") return num(v_toint32(v_touint32(x) * v_p2(v_touint32(y) % 32)))
    if (op == ">>" || op == ">>>") {
      x = (op == ">>") ? v_toint32(x) : v_touint32(x)
      y = x / v_p2(v_touint32(y) % 32)
      x = int(y)
      if (x > y) x--
      return num(x)
    }
    return num(v_toint32(v_bw(op, v_touint32(x), v_touint32(y))))
  }
  if (op == "**") return v_pow(a, b)
  if (a == NAN || b == NAN) return NAN
  x = N[a]; y = N[b]
  if (op == "+") return num(x + y)
  if (op == "-") return num(x - y)
  if (op == "*") return num(x * y)
  if (op == "/") {
    if (y == 0) {
      if (x == 0) return NAN
      return (v_isneg_id(a) != v_isneg_id(b)) ? NINF : PINF
    }
    return num(x / y)
  }
  # %
  if (y == 0 || a == PINF || a == NINF) return NAN
  if (b == PINF || b == NINF || x == 0) return a
  return num(x % y)
}

# ---------- operators ----------

function unary(op, a,   p, t) {
  if (op == "!") return bool(!truth(a))
  if (op == "void") return U
  if (op == "typeof") {
    t = T[a]
    return str(t == "null" ? "object" : t)
  }
  if (op == "+") return tonum(a)
  if (op == "-" || op == "~") {
    p = tonumeric(a)
    if (v_err()) return U
    if (T[p] == "bigint") return big_unary(op, p)
    if (op == "-") return p == NAN ? NAN : num(-N[p])
    return num(-v_toint32(v_ni(p)) - 1)
  }
  return unsupported("unary operator " op)
}

function binary(op, a, b,   x, y, r, t) {
  if (op == "===") return bool(equal(a, b))
  if (op == "!==") return bool(!equal(a, b))
  if (op == "==") { r = v_loose(a, b); return v_err() ? U : bool(r) }
  if (op == "!=") { r = v_loose(a, b); return v_err() ? U : bool(!r) }
  if (op == "+") {
    if (T[a] == "number" && T[b] == "number") return v_arith("+", a, b)
    if (T[a] == "string" && T[b] == "string") return str_cat(a, b)
    if (v_isobj(a)) { a = primitive(a, "default"); if (v_err()) return U }
    if (v_isobj(b)) { b = primitive(b, "default"); if (v_err()) return U }
    if (T[a] == "string" || T[b] == "string") {
      x = tostr(a); if (v_err()) return U
      y = tostr(b); if (v_err()) return U
      return str_cat(x, y)
    }
    return v_numeric_op(op, a, b)
  }
  if (op == "<" || op == ">" || op == "<=" || op == ">=") {
    if (v_isobj(a)) { a = primitive(a, "number"); if (v_err()) return U }
    if (v_isobj(b)) { b = primitive(b, "number"); if (v_err()) return U }
    if (op == "<") r = v_lt(a, b) == 1
    else if (op == ">") r = v_lt(b, a) == 1
    else if (op == "<=") r = v_lt(b, a) == 0
    else r = v_lt(a, b) == 0
    return v_err() ? U : bool(r)
  }
  if (op == "in") {
    if (!v_isobj(b)) return fail("TypeError", "Cannot use 'in' operator to search for a key in a non-object")
    x = tokey(a)
    if (v_err()) return U
    return bool(has(b, x))
  }
  if (op == "instanceof") {
    r = instance(a, b)
    return v_err() ? U : bool(r)
  }
  if (op == "-" || op == "*" || op == "/" || op == "%" || op == "**" || op == "<<" || op == ">>" || op == ">>>" || op == "&" || op == "|" || op == "^")
    return v_numeric_op(op, a, b)
  return unsupported("binary operator " op)
}

# Arithmetic/bitwise after ToNumeric on both operands (a, b may be objects
# only for non-"+" operators; "+" passes primitives).
function v_numeric_op(op, a, b,   x, y) {
  x = tonumeric(a)
  if (v_err()) return U
  y = tonumeric(b)
  if (v_err()) return U
  if (T[x] != T[y]) return fail("TypeError", "Cannot mix BigInt and other types, use explicit conversions")
  if (T[x] == "bigint") {
    if (op == ">>>") return fail("TypeError", "BigInts have no unsigned right shift, use >> instead")
    return big_binary(op, x, y)
  }
  return v_arith(op, x, y)
}
