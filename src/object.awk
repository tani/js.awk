# object.awk - object model, property descriptors, proxies, Object and Reflect builtins.
#
# Storage per object o (ordinary properties, including array elements):
#   Attr[o,k]   "-" followed by any of w e c (data/accessor attributes) and "a" for accessors
#   Prop[o,k]   value (data)      Getter[o,k]/Setter[o,k] function ids or U (accessors)
#   ObK[o,i]    insertion-ordered key slots (0 = tombstone), ObPos[o,k] slot index, ObN[o] slots
# Exotics: ALen[o]/ALRO[o] (Array length, read-only flag), Box[o] (String/Number/Boolean/
# Symbol/BigInt wrapper primitive), PTarget[o]/PHandler[o] (Proxy; handler NIL when revoked).
# Internal-method results: scratch globals ObF/ObV/ObG/ObS set by ob_getown*; copy at once.
# Descriptor arguments are passed flat: (hv,v,hg,g,hs,s,w,e,c) with w/e/c in "", "1", "0".

function obj(p, kind,   o) {
  if (kind == "Date" && DateFreeN) {
    o = DateFree[DateFreeN]; delete DateFree[DateFreeN]; DateFreeN--
    T[o] = "object"; Proto[o] = p; Kind[o] = kind; ObN[o] = 0
    ALen[o] = 0; delete DateV[o]
    GcObj[++GcObjN] = o
    GcZO[o] = GcZDepth; GcZOG[o] = GcZGen[GcZDepth]
    return o
  }
  o = alloc("object")
  Proto[o] = p
  Kind[o] = kind
  ObN[o] = 0
  if (kind == "Array") ALen[o] = 0
  if (kind == "Error") ErrorStack[o] = error_stack()
  GcZO[o] = GcZDepth; GcZOG[o] = GcZGen[GcZDepth]
  return o
}

function isobj(v) {
  return T[v] == "object" || T[v] == "function"
}

function array(   o) {
  o = obj(I[R, "Array.prototype"], "Array")
  ObPlain[o] = 1
  return o
}
function append(o, v,   k) {
  k = ob_ixkey(ALen[o])
  ob_add(o, k, "-wec")
  Prop[o, k] = v
  ObHasIx[o] = 1
  ALen[o]++
}

# ---------------------------------------------------------------- helpers

function ob_h(s) {
  if (!(s in H)) H[s] = utf16(text(s))
  return H[s]
}

function ob_ixkey(i,   k) {
  k = ObIxKey[i]
  if (!k) { k = str(sprintf("%.0f", i)); ObIxKey[i] = k }
  return k
}

function ob_ix(k,   s) {
  if (k in ObIx) return ObIx[k]
  ObIx[k] = -1
  if (T[k] == "string") {
    s = text(k)
    if (length(s) <= 10 && s ~ /^(0|[1-9][0-9]*)$/ && s + 0 < 4294967295) ObIx[k] = s + 0
  }
  return ObIx[k]
}

function ob_lenkey() {
  if (!ObLen) ObLen = str("length")
  return ObLen
}

function ob_kn(k) {
  if (T[k] == "symbol") return "Symbol()"
  if (T[k] == "number" || T[k] == "boolean" || T[k] == "undefined" || T[k] == "null" || T[k] == "bigint")
    return text(tostr(k))
  return text(k)
}

function ob_sort(a, n,   gap, i, j, t) {
  for (gap = int(n / 2); gap > 0; gap = int(gap / 2))
    for (i = gap + 1; i <= n; i++) {
      t = a[i]
      for (j = i; j > gap && a[j - gap] > t; j -= gap) a[j] = a[j - gap]
      a[j] = t
    }
}

function ob_add(o, k, flags) {
  ObN[o]++
  ObK[o, ObN[o]] = k
  ObPos[o, k] = ObN[o]
  Attr[o, k] = flags
  if (ob_ix(k) >= 0) ObHasIx[o] = 1
  else if (Kind[o] == "Array") ObPlain[o] = 0
  if (Kind[o] == "Array" && flags != "-wec") ObPlain[o] = 0
}

function ob_drop(o, k,   p) {
  if (Kind[o] == "Array") ObPlain[o] = 0
  p = ObPos[o, k]
  ObK[o, p] = 0
  delete ObPos[o, k]
  delete Attr[o, k]
  delete Prop[o, k]
  delete Getter[o, k]
  delete Setter[o, k]
  ObDead[o]++
  if (ObDead[o] > 16 && ObDead[o] * 2 > ObN[o]) ob_compact(o)
}

function ob_compact(o,   i, j, k) {
  j = 0
  for (i = 1; i <= ObN[o]; i++) {
    k = ObK[o, i]
    if (k) {
      j++
      if (j != i) {
        ObK[o, j] = k
        ObPos[o, k] = j
      }
    }
  }
  for (i = j + 1; i <= ObN[o]; i++) delete ObK[o, i]
  ObN[o] = j
  ObDead[o] = 0
}

function ob_isfn(f) {
  return T[f] == "function"
}

# ToUint32 of a JS value (runs user code via tonum); returns AWK number
function ob_touint32(v,   n) {
  n = tonum(v)
  if (EX) return 0
  if (n == NAN || n == PINF || n == NINF) return 0
  n = N[n] + 0
  n = (n < 0) ? -int(-n) : int(n)
  n = n % 4294967296
  if (n < 0) n += 4294967296
  return n
}

function ob_tolength(v,   n) {
  n = tonum(v)
  if (EX) return 0
  if (n == NAN || n == NINF) return 0
  if (n == PINF) return 9007199254740991
  n = N[n] + 0
  if (n <= 0) return 0
  n = int(n)
  if (n > 9007199254740991) n = 9007199254740991
  return n
}

function ob_primproto(v,   t) {
  t = T[v]
  if (t == "string") return I[R, "String.prototype"]
  if (t == "number") return I[R, "Number.prototype"]
  if (t == "boolean") return I[R, "Boolean.prototype"]
  if (t == "symbol") return I[R, "Symbol.prototype"]
  return I[R, "BigInt.prototype"]
}

function ob_toobject(v,   t, o) {
  t = T[v]
  if (t == "object" || t == "function") return v
  if (t == "undefined" || t == "null") {
    fail("TypeError", "Cannot convert undefined or null to object")
    return U
  }
  o = obj(ob_primproto(v), toupper(substr(t, 1, 1)) substr(t, 2))
  if (t == "bigint") Kind[o] = "BigInt"
  Box[o] = v
  return o
}

# value of o[i] for JS arrays built by array()/append()
function ob_el(a, i) {
  return Prop[a, ob_ixkey(i)]
}

# CreateListFromArrayLike into a fresh JS array; keysOnly restricts to string/symbol
function ob_list(o, keysOnly,   r, n, i, v) {
  if (!isobj(o)) {
    fail("TypeError", "CreateListFromArrayLike called on non-object")
    return 0
  }
  n = ob_tolength(ob_get(o, ob_lenkey(), o))
  if (EX) return 0
  r = array()
  for (i = 0; i < n; i++) {
    v = ob_get(o, ob_ixkey(i), o)
    if (EX) return 0
    if (keysOnly && T[v] != "string" && T[v] != "symbol") {
      fail("TypeError", "proxy ownKeys result must contain only strings and symbols")
      return 0
    }
    append(r, v)
  }
  return r
}

# Typed array exotic (Kind "TypedArray"); the buffer subsystem supplies:
#   ta_isnum(k) CanonicalNumericIndexString test, ta_valid(o,k) IsValidIntegerIndex,
#   ta_getidx(o,k) element value (U if invalid), ta_setidx(o,k,v) TypedArraySetElement
#   (may throw), ta_len(o) current length (0 when detached/out of bounds).
function ob_tanum(o, k) {
  return Kind[o] == "TypedArray" && T[k] == "string" && ta_isnum(k)
}

# Module namespace: exports are stored as getters (see module.awk) but present as
# writable, enumerable, non-configurable data properties.
function ob_nsown(o, k,   g, v) {
  g = Getter[o, k]
  if (k != str("then") && !module_touch(g)) return 0
  v = invoke(g, o, 0)
  if (EX) return 0
  ObF = "-we"
  ObV = v
  return 2
}

function ob_nsget(o, k,   g) {
  if (!module_touch_key(o, k)) return U
  if (!((o, k) in Attr)) return U
  g = Getter[o, k]
  if (k != str("then") && !module_touch(g)) return U
  return invoke(g, o, 0)
}

# mapped arguments [[DefineOwnProperty]]
function ob_argdef(o, k, hv, v, hg, g, hs, s, w, e, c,   ev, bn, nhv, nv) {
  ev = ArgEnv[o]; bn = ArgBinding[o, k]
  nhv = hv; nv = v
  if (!hg && !hs && !hv && w == "0") {
    nhv = 1
    nv = Cell[ev, bn]
  }
  if (!ob_ordef(o, k, nhv, nv, hg, g, hs, s, w, e, c)) return 0
  if (hg || hs) delete ArgBinding[o, k]
  else {
    if (hv) Cell[ev, bn] = v
    if (w == "0") delete ArgBinding[o, k]
  }
  return 1
}

# ------------------------------------------------------- descriptors

# own stored/virtual property lookup, no proxies: 0 absent, 1 stored, 2 virtual
function ob_getown_ord(o, k,   kd, ix, n) {
  if (T[k] == "number" && Kind[o] == "TypedArray") {
    ix = ta_numidx(o, k)
    if (ix >= 0) {
      ObF = ta_immutable(o) ? "-e" : "-wec"
      ObV = buffer_tget(o, ix)
      return 2
    }
    return 0
  }
  if ((o, k) in Attr) {
    ObF = Attr[o, k]
    if (index(ObF, "a")) {
      if (Kind[o] == "Module" && T[k] == "string") return ob_nsown(o, k)
      ObG = Getter[o, k]
      ObS = Setter[o, k]
    } else {
      ObV = Prop[o, k]
      if (Kind[o] == "Arguments" && ((o, k) in ArgBinding)) ObV = Cell[ArgEnv[o], ArgBinding[o, k]]
    }
    return 1
  }
  kd = Kind[o]
  if (kd == "TypedArray") {
    if (ob_tanum(o, k) && ta_valid(o, k)) {
      ObF = ta_immutable(o) ? "-e" : "-wec"
      ObV = ta_getidx(o, k)
      return 2
    }
    return 0
  }
  if (kd == "Array") {
    if (k == ob_lenkey()) {
      ObF = ALRO[o] ? "-" : "-w"
      ObV = num(ALen[o])
      return 2
    }
  } else   if (kd == "String") {
    if (k == ob_lenkey()) {
      ObF = "-"
      ObV = num(str_len(Box[o]))
      return 2
    }
    ix = ob_ix(k)
    if (ix >= 0 && ix < str_len(Box[o])) {
      ObF = "-e"
      ObV = str16(substr(str_hex(Box[o]), ix * 4 + 1, 4))
      return 2
    }
  }
  return 0
}

# [[GetOwnProperty]]: returns 1/0, result in ObF/ObV/ObG/ObS
function ob_getown(o, k) {
  if (Kind[o] == "Proxy") return ob_pgetown(o, k)
  if (Kind[o] == "Module" && T[k] == "string") {
    if (!module_touch_key(o, k)) return 0
  }
  return ob_getown_ord(o, k)
}

function ob_valid(af, av, ag, as, hv, v, hg, g, hs, s, w, e, c,   isacc, dacc) {
  if (!hv && !hg && !hs && w == "" && e == "" && c == "") return 1
  isacc = index(af, "a") > 0
  if (!index(af, "c")) {
    if (c == "1") return 0
    if (e != "" && (e == "1") != (index(af, "e") > 0)) return 0
    if (hv || w != "" || hg || hs) {
      dacc = (hg || hs) ? 1 : 0
      if (dacc != isacc) return 0
      if (isacc) {
        if (hg && !same(g, ag)) return 0
        if (hs && !same(s, as)) return 0
      } else if (!index(af, "w")) {
        if (w == "1") return 0
        if (hv && !same(v, av)) return 0
      }
    }
  }
  return 1
}

# ordinary [[DefineOwnProperty]] on stored properties (virtual ones only validate)
function ob_ordef(o, k, hv, v, hg, g, hs, s, w, e, c,   f, af, av, ag, as, isacc, ce, cc, cw, nf) {
  f = ob_getown_ord(o, k)
  if (!f) {
    if (FrozenExt[o]) return 0
    if (hg || hs) {
      ob_add(o, k, "-" (e == "1" ? "e" : "") (c == "1" ? "c" : "") "a")
      Getter[o, k] = hg ? g : U
      Setter[o, k] = hs ? s : U
    } else {
      ob_add(o, k, "-" (w == "1" ? "w" : "") (e == "1" ? "e" : "") (c == "1" ? "c" : ""))
      Prop[o, k] = hv ? v : U
    }
    return 1
  }
  af = ObF; av = ObV; ag = ObG; as = ObS
  if (!ob_valid(af, av, ag, as, hv, v, hg, g, hs, s, w, e, c)) return 0
  if (f == 2) return 1
  isacc = index(af, "a") > 0
  ce = (e == "") ? (index(af, "e") > 0) : (e == "1")
  cc = (c == "") ? (index(af, "c") > 0) : (c == "1")
  if (isacc && (hv || w != "")) {
    Attr[o, k] = "-" (w == "1" ? "w" : "") (ce ? "e" : "") (cc ? "c" : "")
    Prop[o, k] = hv ? v : U
    delete Getter[o, k]
    delete Setter[o, k]
  } else if (!isacc && (hg || hs)) {
    Attr[o, k] = "-" (ce ? "e" : "") (cc ? "c" : "") "a"
    Getter[o, k] = hg ? g : U
    Setter[o, k] = hs ? s : U
    delete Prop[o, k]
  } else if (isacc) {
    Attr[o, k] = "-" (ce ? "e" : "") (cc ? "c" : "") "a"
    if (hg) Getter[o, k] = g
    if (hs) Setter[o, k] = s
  } else {
    cw = (w == "") ? (index(af, "w") > 0) : (w == "1")
    Attr[o, k] = "-" (cw ? "w" : "") (ce ? "e" : "") (cc ? "c" : "")
    if (hv) Prop[o, k] = v
  }
  return 1
}

# ArraySetLength / [[DefineOwnProperty]] of "length"
function ob_alen(o, hv, v, hg, g, hs, s, w, e, c,   nl, nv, af, old, i, n, tmp, k) {
  if (!hv) {
    af = ALRO[o] ? "-" : "-w"
    if (!ob_valid(af, num(ALen[o]), U, U, 0, U, hg, g, hs, s, w, e, c)) return 0
    if (w == "0") ALRO[o] = 1
    return 1
  }
  nl = ob_touint32(v)
  if (EX) return 0
  nv = tonum(v)
  if (EX) return 0
  if (nv == NAN || nv == PINF || nv == NINF || N[nv] + 0 != nl) {
    fail("RangeError", "Invalid array length")
    return 0
  }
  # Either conversion above can change the length descriptor.
  af = ALRO[o] ? "-" : "-w"
  if (!ob_valid(af, num(ALen[o]), U, U, 1, num(nl), hg, g, hs, s, w, e, c)) return 0
  old = ALen[o]
  if (nl >= old) {
    ALen[o] = nl
    if (w == "0") ALRO[o] = 1
    return 1
  }
  if (nl == 0 && old > 0 && ObHasIx[o] && ObDead[o] == 0 && ObN[o] == old) {
    if (ObPlain[o]) {
      for (i = 1; i <= ObN[o]; i++) {
        k = ObK[o, i]
        delete Attr[o, k]; delete Prop[o, k]
      }
      ObN[o] = 0; ObDead[o] = 0; ObHasIx[o] = 0
      ALen[o] = 0
      if (w == "0") ALRO[o] = 1
      return 1
    }
    n = 1
    for (i = 1; i <= ObN[o]; i++) {
      k = ObK[o, i]
      if (!k || ob_ix(k) < 0 || Attr[o, k] != "-wec") { n = 0; break }
    }
    if (n) {
      for (i = 1; i <= ObN[o]; i++) {
        k = ObK[o, i]
        delete Attr[o, k]; delete Prop[o, k]
      }
      ObN[o] = 0; ObDead[o] = 0; ObHasIx[o] = 0
      ALen[o] = 0
      if (w == "0") ALRO[o] = 1
      return 1
    }
  }
  ObPlain[o] = 0
  n = 0
  tmp[0] = 0
  if (ObHasIx[o])
    for (i = 1; i <= ObN[o]; i++) {
      k = ObK[o, i]
      if (k && ob_ix(k) >= nl) tmp[++n] = ob_ix(k)
    }
  ob_sort(tmp, n)
  for (i = n; i >= 1; i--) {
    k = ob_ixkey(tmp[i])
    if (index(Attr[o, k], "c")) ob_drop(o, k)
    else {
      ALen[o] = tmp[i] + 1
      if (w == "0") ALRO[o] = 1
      return 0
    }
  }
  ALen[o] = nl
  if (w == "0") ALRO[o] = 1
  return 1
}

# [[DefineOwnProperty]]
function ob_defown(o, k, hv, v, hg, g, hs, s, w, e, c,   kd, ix, f) {
  kd = Kind[o]
  if (kd == "Proxy") return ob_pdef(o, k, hv, v, hg, g, hs, s, w, e, c)
  if (kd == "Array") {
    if (k == ob_lenkey()) return ob_alen(o, hv, v, hg, g, hs, s, w, e, c)
    ObPlain[o] = 0
    ix = ob_ix(k)
    if (ix >= 0 && ix >= ALen[o] && ALRO[o]) return 0
    f = ob_ordef(o, k, hv, v, hg, g, hs, s, w, e, c)
    if (f && ix >= ALen[o]) ALen[o] = ix + 1
    return f
  }
  if (kd == "Arguments" && ((o, k) in ArgBinding)) return ob_argdef(o, k, hv, v, hg, g, hs, s, w, e, c)
  if (kd == "Module" && T[k] == "string") {
    if (!module_touch_key(o, k)) return 0
    f = ob_getown_ord(o, k)
    if (EX || !f) return 0
    if (c == "1" || e == "0" || hg || hs || w == "0") return 0
    return hv ? same(v, ObV) : 1
  }
  if (ob_tanum(o, k)) {
    if (!ta_valid(o, k)) return 0
    if (ta_immutable(o)) {
      if (c == "1" || e == "0" || hg || hs || w == "1") return 0
      return !hv || same(v, ta_getidx(o, k))
    }
    if (c == "0" || e == "0" || hg || hs || w == "0") return 0
    if (hv) {
      ta_setidx(o, k, v)
      if (EX) return 0
    }
    return 1
  }
  return ob_ordef(o, k, hv, v, hg, g, hs, s, w, e, c)
}

# ToPropertyDescriptor: result in ObDhv.. ObDc; 1 on success
function ob_topd(d,   k, x) {
  if (!isobj(d)) {
    fail("TypeError", "Property description must be an object")
    return 0
  }
  ObDhv = 0; ObDhg = 0; ObDhs = 0; ObDw = ""; ObDe = ""; ObDc = ""
  k = str("enumerable")
  if (ob_has(d, k)) { x = ob_get(d, k, d); if (EX) return 0; ObDe = truth(x) ? "1" : "0" }
  if (EX) return 0
  k = str("configurable")
  if (ob_has(d, k)) { x = ob_get(d, k, d); if (EX) return 0; ObDc = truth(x) ? "1" : "0" }
  if (EX) return 0
  k = str("value")
  if (ob_has(d, k)) { ObDv = ob_get(d, k, d); if (EX) return 0; ObDhv = 1 }
  if (EX) return 0
  k = str("writable")
  if (ob_has(d, k)) { x = ob_get(d, k, d); if (EX) return 0; ObDw = truth(x) ? "1" : "0" }
  if (EX) return 0
  k = str("get")
  if (ob_has(d, k)) {
    ObDg = ob_get(d, k, d)
    if (EX) return 0
    if (ObDg != U && !ob_isfn(ObDg)) { fail("TypeError", "Getter must be a function"); return 0 }
    ObDhg = 1
  }
  if (EX) return 0
  k = str("set")
  if (ob_has(d, k)) {
    ObDs = ob_get(d, k, d)
    if (EX) return 0
    if (ObDs != U && !ob_isfn(ObDs)) { fail("TypeError", "Setter must be a function"); return 0 }
    ObDhs = 1
  }
  if (EX) return 0
  if ((ObDhg || ObDhs) && (ObDhv || ObDw != "")) {
    fail("TypeError", "Invalid property descriptor. Cannot both specify accessors and a value or writable attribute")
    return 0
  }
  return 1
}

# object from (possibly partial) descriptor
function ob_frompd(hv, v, hg, g, hs, s, w, e, c,   d) {
  d = obj(I[R, "Object.prototype"], "Object")
  if (hv) define(d, str("value"), v, "wec")
  if (w != "") define(d, str("writable"), bool(w == "1"), "wec")
  if (hg) define(d, str("get"), g, "wec")
  if (hs) define(d, str("set"), s, "wec")
  if (e != "") define(d, str("enumerable"), bool(e == "1"), "wec")
  if (c != "") define(d, str("configurable"), bool(c == "1"), "wec")
  return d
}

# descriptor object from the current ObF/ObV/ObG/ObS
function ob_fromown(  af) {
  af = ObF
  if (index(af, "a")) return ob_frompd(0, U, 1, ObG, 1, ObS, "", index(af, "e") ? "1" : "0", index(af, "c") ? "1" : "0")
  return ob_frompd(1, ObV, 0, U, 0, U, index(af, "w") ? "1" : "0", index(af, "e") ? "1" : "0", index(af, "c") ? "1" : "0")
}

# ------------------------------------------------------- internal methods

function ob_gpo(o) {
  if (Kind[o] == "Proxy") return ob_pgpo(o)
  return Proto[o]
}

function ob_spo(o, p,   cur) {
  if (Kind[o] == "Proxy") return ob_pspo(o, p)
  if (p == Proto[o]) return 1
  if (FrozenExt[o] || ObImm[o]) return 0
  for (cur = p; cur != NIL; cur = Proto[cur]) {
    if (cur == o) return 0
    if (Kind[cur] == "Proxy") break
  }
  Proto[o] = p
  return 1
}

function ob_isext(o) {
  if (Kind[o] == "Proxy") return ob_pisext(o)
  return FrozenExt[o] ? 0 : 1
}

function ob_pe(o,   b) {
  if (Kind[o] == "Proxy") return ob_ppe(o)
  if (Kind[o] == "TypedArray") {
    b = TaBuf[o]
    # Indexed properties must not disappear and reappear after a resize.
    if (TaLen[o] < 0 || (BufMax[b] >= 0 && !BufSh[b])) return 0
  }
  FrozenExt[o] = 1
  return 1
}

function ob_has(o, k,   cur, f) {
  if (T[k] == "number" && Kind[o] == "TypedArray") return ta_numidx(o, k) >= 0 ? 1 : 0
  for (cur = o; ; cur = Proto[cur]) {
    if (Kind[cur] == "Proxy") return ob_phas(cur, k)
    if (ob_tanum(cur, k)) return ta_valid(cur, k) ? 1 : 0
    if (Kind[cur] == "Module" && T[k] == "string") {
      if (!module_touch_key(cur, k)) return 0
    }
    if ((cur, k) in Attr) return 1
    if (ob_getown_ord(cur, k)) return 1
    if (Proto[cur] == NIL) return 0
  }
}

function ob_get(o, k, rcv,   cur, g, ix) {
  if (T[k] == "number") {
    if (Kind[o] == "TypedArray") {
      ix = ta_numidx(o, k)
      return ix >= 0 ? buffer_tget(o, ix) : U
    }
    k = tokey(k)
  }
  for (cur = o; ; cur = Proto[cur]) {
    if (Kind[cur] == "Proxy") return ob_pget(cur, k, rcv)
    if (ob_tanum(cur, k)) return ta_getidx(cur, k)
    if (Kind[cur] == "Module" && T[k] == "string") return ob_nsget(cur, k)
    if ((cur, k) in Attr) {
      if (index(Attr[cur, k], "a")) {
        g = Getter[cur, k]
        if (g == U) return U
        return invoke(g, rcv, 0)
      }
      if (Kind[cur] == "Arguments" && ((cur, k) in ArgBinding)) return Cell[ArgEnv[cur], ArgBinding[cur, k]]
      return Prop[cur, k]
    }
    if (ob_getown_ord(cur, k)) {
      if (index(ObF, "a")) {
        if (ObG == U) return U
        return invoke(ObG, rcv, 0)
      }
      return ObV
    }
    if (Proto[cur] == NIL) return U
  }
}

function ob_set(o, k, v, rcv,   cur, f, af, as, ex, kd, ix, proto) {
    if (T[k] == "number") {
      if (Kind[o] == "TypedArray" && rcv == o) {
        if (ta_immutable(o)) return 0
        v = buffer_conv(o, v)
        if (EX || FAULT) return 0
        ix = ta_numidx(o, k)
        if (ix >= 0) buffer_tset(o, ix, v)
        return 1
      }
      k = tokey(k)
    }
    if (o == rcv && Kind[o] == "Module") return 0
    if (o == rcv && Kind[o] == "Arguments" && ((o, k) in ArgBinding)) Cell[ArgEnv[o], ArgBinding[o, k]] = v
  # Dense Array stores are the hot path in array-building code.  Keep the
  # exotic invariant (index >= length updates length) while bypassing the
  # generic descriptor walk when the prototype chain cannot intercept.
  if (rcv == o && Kind[o] == "Array" && !FrozenExt[o]) {
    ix = ob_ix(k)
    if (ix >= 0) {
      if ((o, k) in Attr) {
        if (!index(Attr[o, k], "a")) {
          if (!index(Attr[o, k], "w")) return 0
          Prop[o, k] = v
          return 1
        }
      } else {
        proto = Proto[o]
        if (proto == I[R, "Array.prototype"] && Proto[proto] == I[R, "Object.prototype"] &&
            !ObHasIx[proto] && !ObHasIx[I[R, "Object.prototype"]]) {
          if (ALRO[o] && ix >= ALen[o]) return 0
          ob_add(o, k, "-wec")
          Prop[o, k] = v
          ObHasIx[o] = 1
          if (!ALRO[o] && ix >= ALen[o]) ALen[o] = ix + 1
          return 1
        }
      }
    }
  }
  for (cur = o; ; cur = Proto[cur]) {
    if (Kind[cur] == "Proxy") return ob_pset(cur, k, v, rcv)
    if (Kind[cur] == "Module") {
      f = ob_getown_ord(cur, k)
      if (EX) return 0
      if (f) break
      if (Proto[cur] == NIL) break
      continue
    }
    if (ob_tanum(cur, k)) {
      if (ta_immutable(cur)) return 0
      if (rcv == cur) {
        ta_setidx(cur, k, v)
        return EX ? 0 : 1
      }
      if (!ta_valid(cur, k)) return 1
      f = 2
      ObF = "-wec"
      break
    }
    f = ob_getown_ord(cur, k)
    if (f) break
    if (Proto[cur] == NIL) break
  }
  if (!f) {
    af = "-wec"
  } else {
    af = ObF; as = ObS
    if (index(af, "a")) {
      if (as == U) return 0
      invoke(as, rcv, 1, v)
      return EX ? 0 : 1
    }
  }
  if (!index(af, "w")) return 0
  if (!isobj(rcv)) return 0
  if (f == 1 && rcv == cur) {
    Prop[cur, k] = v
    return 1
  }
  if (Kind[rcv] == "Module") {
    if (!module_touch_key(rcv, k)) return 0
    ex = ob_getown(rcv, k)
    if (EX) return 0
    if (ex) return 0
  }
  if (Kind[rcv] != "Proxy" && (rcv, k) in Attr) {
    if (index(Attr[rcv, k], "a") || !index(Attr[rcv, k], "w")) return 0
    Prop[rcv, k] = v
    return 1
  }
  ex = ob_getown(rcv, k)
  if (EX) return 0
  if (ex) {
    if (index(ObF, "a") || !index(ObF, "w")) return 0
    return ob_defown(rcv, k, 1, v, 0, U, 0, U, "", "", "")
  }
  return ob_defown(rcv, k, 1, v, 0, U, 0, U, "1", "1", "1")
}

function ob_del(o, k,   kd) {
  kd = Kind[o]
  if (T[k] == "number" && kd == "TypedArray") return ta_numidx(o, k) >= 0 ? 0 : 1
  if (T[k] == "number" && kd == "String") k = tokey(k)
  if (kd == "Proxy") return ob_pdel(o, k)
  if (kd == "Module" && T[k] == "string") {
    if (!module_touch_key(o, k)) return 0
  }
  if ((o, k) in Attr) {
    if (!index(Attr[o, k], "c")) return 0
    ob_drop(o, k)
    if (kd == "Arguments") delete ArgBinding[o, k]
    return 1
  }
  if (kd == "TypedArray" && ob_tanum(o, k)) return ta_valid(o, k) ? 0 : 1
  if ((kd == "Array" || kd == "String") && ob_getown_ord(o, k)) return 0
  return 1
}

function ob_ownkeys(o, ws, wy,   r, kd, i, k, n, tmp, u) {
  if (Kind[o] == "Proxy") return ob_pownkeys(o, ws, wy)
  if (Kind[o] == "Module") {
    if (!module_touch_ns(o)) return 0
  }
  r = array()
  kd = Kind[o]
  if (ws) {
    if (kd == "String") {
      u = str_len(Box[o])
      for (i = 0; i < u; i++) append(r, ob_ixkey(i))
    }
    if (kd == "TypedArray") {
      u = ta_len(o)
      for (i = 0; i < u; i++) append(r, ob_ixkey(i))
    }
    if (ObHasIx[o] && kd != "Module") {
      n = 0
      tmp[0] = 0
      for (i = 1; i <= ObN[o]; i++) {
        k = ObK[o, i]
        if (k && ob_ix(k) >= 0) tmp[++n] = ob_ix(k)
      }
      ob_sort(tmp, n)
      for (i = 1; i <= n; i++) append(r, ob_ixkey(tmp[i]))
    }
    if (kd == "Array" || kd == "String") append(r, ob_lenkey())
    for (i = 1; i <= ObN[o]; i++) {
      k = ObK[o, i]
      if (k && T[k] == "string" && (kd == "Module" || ob_ix(k) < 0)) append(r, k)
    }
  }
  if (wy)
    for (i = 1; i <= ObN[o]; i++) {
      k = ObK[o, i]
      if (k && T[k] == "symbol") append(r, k)
    }
  return r
}

# ------------------------------------------------------- proxies

# trap lookup: >0 trap, -1 none, 0 error (EX set)
function ob_trap(p, name,   h, t) {
  h = PHandler[p]
  if (!h || h == NIL) {
    fail("TypeError", "Cannot perform '" name "' on a proxy that has been revoked")
    return 0
  }
  t = ob_get(h, str(name), h)
  if (EX) return 0
  if (t == U || t == NIL) return -1
  if (!ob_isfn(t)) {
    fail("TypeError", name " trap is not a function")
    return 0
  }
  return t
}

function ob_pgetown(p, k,   t, h, tg, r, f, af, av, ag, as, ext, hv, v, hg, g, hs, s, w, e, c, cr) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "getOwnPropertyDescriptor")
  if (t == 0) return 0
  if (t < 0) return ob_getown(tg, k)
  r = invoke(t, h, 2, tg, k)
  if (EX) return 0
  if (r != U && !isobj(r)) {
    fail("TypeError", "getOwnPropertyDescriptor trap returned neither object nor undefined")
    return 0
  }
  f = ob_getown(tg, k)
  if (EX) return 0
  af = ObF; av = ObV; ag = ObG; as = ObS
  if (r == U) {
    if (!f) return 0
    if (!index(af, "c")) { fail("TypeError", "getOwnPropertyDescriptor trap returned undefined for non-configurable property"); return 0 }
    ext = ob_isext(tg)
    if (EX) return 0
    if (!ext) { fail("TypeError", "getOwnPropertyDescriptor trap returned undefined for property of non-extensible target"); return 0 }
    return 0
  }
  ext = ob_isext(tg)
  if (EX) return 0
  if (!ob_topd(r)) return 0
  hv = ObDhv; v = ObDv; hg = ObDhg; g = ObDg; hs = ObDhs; s = ObDs; w = ObDw; e = ObDe; c = ObDc
  # CompletePropertyDescriptor
  if (!hg && !hs) {
    if (!hv) { hv = 1; v = U }
    if (w == "") w = "0"
  } else {
    if (!hg) { hg = 1; g = U }
    if (!hs) { hs = 1; s = U }
  }
  if (e == "") e = "0"
  if (c == "") c = "0"
  if (!f) {
    if (!ext) { fail("TypeError", "getOwnPropertyDescriptor trap reported a property on a non-extensible target"); return 0 }
  } else if (!ob_valid(af, av, ag, as, hv, v, hg, g, hs, s, w, e, c)) {
    fail("TypeError", "getOwnPropertyDescriptor trap result is incompatible with the target property")
    return 0
  }
  if (c == "0") {
    if (!f || index(af, "c")) { fail("TypeError", "getOwnPropertyDescriptor trap reported non-configurable for a configurable property"); return 0 }
    if (hv && w == "0" && index(af, "w")) { fail("TypeError", "getOwnPropertyDescriptor trap reported non-writable for a writable property"); return 0 }
  }
  ObF = "-" (w == "1" ? "w" : "") (e == "1" ? "e" : "") (c == "1" ? "c" : "") (hg ? "a" : "")
  ObV = v; ObG = g; ObS = s
  return 1
}

function ob_pdef(p, k, hv, v, hg, g, hs, s, w, e, c,   t, h, tg, d, td, af, av, ag, as, ext, nc) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "defineProperty")
  if (t == 0) return 0
  if (t < 0) return ob_defown(tg, k, hv, v, hg, g, hs, s, w, e, c)
  d = ob_frompd(hv, v, hg, g, hs, s, w, e, c)
  if (!truth(invoke(t, h, 3, tg, k, d))) return 0
  if (EX) return 0
  td = ob_getown(tg, k)
  if (EX) return 0
  af = ObF; av = ObV; ag = ObG; as = ObS
  ext = ob_isext(tg)
  if (EX) return 0
  nc = (c == "0")
  if (!td) {
    if (!ext) { fail("TypeError", "defineProperty trap added a property to a non-extensible target"); return 0 }
    if (nc) { fail("TypeError", "defineProperty trap defined a non-configurable property missing on the target"); return 0 }
  } else {
    if (!ob_valid(af, av, ag, as, hv, v, hg, g, hs, s, w, e, c)) { fail("TypeError", "defineProperty trap result is incompatible with the target property"); return 0 }
    if (nc && index(af, "c")) { fail("TypeError", "defineProperty trap defined a non-configurable property that is configurable on the target"); return 0 }
    if (!index(af, "a") && !index(af, "c") && index(af, "w") && w == "0") { fail("TypeError", "defineProperty trap made a writable property non-writable"); return 0 }
  }
  return 1
}

function ob_phas(p, k,   t, h, tg, r, td, ext) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "has")
  if (t == 0) return 0
  if (t < 0) return ob_has(tg, k)
  r = truth(invoke(t, h, 2, tg, k))
  if (EX) return 0
  if (!r) {
    td = ob_getown(tg, k)
    if (EX) return 0
    if (td) {
      if (!index(ObF, "c")) { fail("TypeError", "has trap hid a non-configurable property"); return 0 }
      ext = ob_isext(tg)
      if (EX) return 0
      if (!ext) { fail("TypeError", "has trap hid a property of a non-extensible target"); return 0 }
    }
  }
  return r
}

function ob_pget(p, k, rcv,   t, h, tg, v, f) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "get")
  if (t == 0) return U
  if (t < 0) return ob_get(tg, k, rcv)
  v = invoke(t, h, 3, tg, k, rcv)
  if (EX) return U
  f = ob_getown(tg, k)
  if (EX) return U
  if (f && !index(ObF, "c")) {
    if (index(ObF, "a")) {
      if (ObG == U && v != U) { fail("TypeError", "get trap result must be undefined for non-configurable accessor without getter"); return U }
    } else if (!index(ObF, "w") && !same(v, ObV)) {
      fail("TypeError", "get trap result differs from non-writable, non-configurable property value")
      return U
    }
  }
  return v
}

function ob_pset(p, k, v, rcv,   t, h, tg, f) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "set")
  if (t == 0) return 0
  if (t < 0) return ob_set(tg, k, v, rcv)
  if (!truth(invoke(t, h, 4, tg, k, v, rcv))) return 0
  if (EX) return 0
  f = ob_getown(tg, k)
  if (EX) return 0
  if (f && !index(ObF, "c")) {
    if (index(ObF, "a")) {
      if (ObS == U) { fail("TypeError", "set trap returned true for non-configurable accessor without setter"); return 0 }
    } else if (!index(ObF, "w") && !same(v, ObV)) {
      fail("TypeError", "set trap returned true for non-writable, non-configurable property with a different value")
      return 0
    }
  }
  return 1
}

function ob_pdel(p, k,   t, h, tg, f, ext) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "deleteProperty")
  if (t == 0) return 0
  if (t < 0) return ob_del(tg, k)
  if (!truth(invoke(t, h, 2, tg, k))) return 0
  if (EX) return 0
  f = ob_getown(tg, k)
  if (EX) return 0
  if (!f) return 1
  if (!index(ObF, "c")) { fail("TypeError", "deleteProperty trap deleted a non-configurable property"); return 0 }
  ext = ob_isext(tg)
  if (EX) return 0
  if (!ext) { fail("TypeError", "deleteProperty trap deleted a property of a non-extensible target"); return 0 }
  return 1
}

function ob_pgpo(p,   t, h, tg, r, ext, tp) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "getPrototypeOf")
  if (t == 0) return U
  if (t < 0) return ob_gpo(tg)
  r = invoke(t, h, 1, tg)
  if (EX) return U
  if (r != NIL && !isobj(r)) { fail("TypeError", "getPrototypeOf trap returned neither object nor null"); return U }
  ext = ob_isext(tg)
  if (EX) return U
  if (ext) return r
  tp = ob_gpo(tg)
  if (EX) return U
  if (!same(r, tp)) { fail("TypeError", "getPrototypeOf trap result differs from non-extensible target's prototype"); return U }
  return r
}

function ob_pspo(p, pr,   t, h, tg, ext, tp) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "setPrototypeOf")
  if (t == 0) return 0
  if (t < 0) return ob_spo(tg, pr)
  if (!truth(invoke(t, h, 2, tg, pr))) return 0
  if (EX) return 0
  ext = ob_isext(tg)
  if (EX) return 0
  if (ext) return 1
  tp = ob_gpo(tg)
  if (EX) return 0
  if (!same(pr, tp)) { fail("TypeError", "setPrototypeOf trap returned true for non-extensible target with a different prototype"); return 0 }
  return 1
}

function ob_pisext(p,   t, h, tg, r, tr) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "isExtensible")
  if (t == 0) return 0
  if (t < 0) return ob_isext(tg)
  r = truth(invoke(t, h, 1, tg))
  if (EX) return 0
  tr = ob_isext(tg)
  if (EX) return 0
  if (r != tr) { fail("TypeError", "isExtensible trap result differs from target"); return 0 }
  return r
}

function ob_ppe(p,   t, h, tg, r, ext) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "preventExtensions")
  if (t == 0) return 0
  if (t < 0) return ob_pe(tg)
  r = truth(invoke(t, h, 1, tg))
  if (EX) return 0
  if (r) {
    ext = ob_isext(tg)
    if (EX) return 0
    if (ext) { fail("TypeError", "preventExtensions trap returned true but target is extensible"); return 0 }
  }
  return r
}

function ob_pownkeys(p, ws, wy,   t, h, tg, ra, list, n, i, k, seen, tk, nt, ext, f, nonconf, nnc, conf, ncf, un, nun, r) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "ownKeys")
  if (t == 0) return 0
  if (t < 0) return ob_ownkeys(tg, ws, wy)
  ra = invoke(t, h, 1, tg)
  if (EX) return 0
  list = ob_list(ra, 1)
  if (EX) return 0
  n = ALen[list]
  for (i = 0; i < n; i++) {
    k = ob_el(list, i)
    if (k in seen) { fail("TypeError", "ownKeys trap result contains duplicate entries"); return 0 }
    seen[k] = 1
    un[k] = 1
  }
  nun = n
  ext = ob_isext(tg)
  if (EX) return 0
  tk = ob_ownkeys(tg, 1, 1)
  if (EX) return 0
  nt = ALen[tk]
  nnc = 0; ncf = 0
  for (i = 0; i < nt; i++) {
    k = ob_el(tk, i)
    f = ob_getown(tg, k)
    if (EX) return 0
    if (f && !index(ObF, "c")) nonconf[++nnc] = k
    else conf[++ncf] = k
  }
  if (ext && nnc == 0) {
    # fallthrough to filtering
  } else {
    for (i = 1; i <= nnc; i++) {
      k = nonconf[i]
      if (!(k in un)) { fail("TypeError", "ownKeys trap result omits a non-configurable key"); return 0 }
      delete un[k]
      nun--
    }
    if (!ext) {
      for (i = 1; i <= ncf; i++) {
        k = conf[i]
        if (!(k in un)) { fail("TypeError", "ownKeys trap result omits a key of a non-extensible target"); return 0 }
        delete un[k]
        nun--
      }
      if (nun > 0) { fail("TypeError", "ownKeys trap result adds keys to a non-extensible target"); return 0 }
    }
  }
  r = array()
  for (i = 0; i < n; i++) {
    k = ob_el(list, i)
    if ((T[k] == "string" && ws) || (T[k] == "symbol" && wy)) append(r, k)
  }
  return r
}

function ob_pcheck(p) {
  if (!PHandler[p] || PHandler[p] == NIL) {
    fail("TypeError", "Cannot perform operation on a proxy that has been revoked")
    return 0
  }
  return 1
}

# [[Call]] of a callable proxy; arr is a JS array of arguments
function proxy_call(p, receiver, arr,   t, h, tg) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "apply")
  if (t == 0) return U
  if (t < 0) return ob_apply(tg, receiver, arr, 0, 0)
  return invoke(t, h, 3, tg, receiver, arr)
}

# [[Construct]] of a constructor proxy
function proxy_construct(p, arr, nt,   t, h, tg, r) {
  h = PHandler[p]; tg = PTarget[p]
  t = ob_trap(p, "construct")
  if (t == 0) return U
  if (t < 0) return ob_apply(tg, U, arr, 1, nt)
  r = invoke(t, h, 3, tg, arr, nt)
  if (EX) return U
  if (!isobj(r)) { fail("TypeError", "proxy [[Construct]] must return an object"); return U }
  return r
}

function proxy_isctor(p) {
  return PCtor[p] ? 1 : 0
}

function proxy_create(tg, h,   p) {
  if (!isobj(tg) || !isobj(h)) {
    fail("TypeError", "Cannot create proxy with a non-object as target or handler")
    return U
  }
  p = obj(NIL, "Proxy")
  T[p] = T[tg]
  PTarget[p] = tg
  PHandler[p] = h
  PCtor[p] = isctor(tg) ? 1 : 0
  return p
}

# IsArray
function isarray(v) {
  if (!isobj(v)) return 0
  if (Kind[v] == "Array") return 1
  if (Kind[v] == "Proxy") {
    if (!PHandler[v] || PHandler[v] == NIL) {
      fail("TypeError", "Cannot perform 'IsArray' on a proxy that has been revoked")
      return 0
    }
    return isarray(PTarget[v])
  }
  return 0
}

# ------------------------------------------------------- public API

function get(o, k,   t, ix, hu) {
  if (isobj(o)) return ob_get(o, k, o)
  t = T[o]
  if (t == "undefined" || t == "null") {
    fail("TypeError", "Cannot read properties of " t " (reading '" ob_kn(k) "')")
    return U
  }
  if (t == "string") {
    if (T[k] == "number") {
      if (k == v_zero || k == NZERO) ix = 0
      else if (k == NAN || k == PINF || k == NINF) ix = -1
      else {
        ix = N[k]
        if (ix < 0 || ix != int(ix) || ix >= str_len(o)) ix = -1
        else ix = int(ix)
      }
      if (ix >= 0) return str_chr(str_unit(o, ix))
      k = tokey(k)
    }
    if (k == ob_lenkey()) return num(str_len(o))
    ix = ob_ix(k)
    if (ix >= 0 && ix < str_len(o)) return str16(substr(str_hex(o), ix * 4 + 1, 4))
  }
  return ob_get(ob_primproto(o), k, o)
}

function put(o, k, v, strict,   t, ix, ok) {
  if (isobj(o)) {
    ok = ob_set(o, k, v, o)
    if (!EX && !ok && strict) fail("TypeError", "Cannot assign to read only property '" ob_kn(k) "' of object")
    return v
  }
  if (T[k] == "number") k = tokey(k)
  t = T[o]
  if (t == "undefined" || t == "null") {
    fail("TypeError", "Cannot set properties of " t " (setting '" ob_kn(k) "')")
    return v
  }
  ok = 1
  if (t == "string") {
    if (k == ob_lenkey()) ok = 0
    else {
      ix = ob_ix(k)
      if (ix >= 0 && ix < str_len(o)) ok = 0
    }
  }
  if (ok) ok = ob_set(ob_primproto(o), k, v, o)
  if (!EX && !ok && strict) fail("TypeError", "Cannot assign to property '" ob_kn(k) "' of a primitive value")
  return v
}

function define(o, k, v, flags) {
  return ob_defown(o, k, 1, v, 0, U, 0, U, index(flags, "w") ? "1" : "0", index(flags, "e") ? "1" : "0", index(flags, "c") ? "1" : "0")
}

function accessor(o, k, getter, setter, flags) {
  return ob_defown(o, k, 0, U, 1, getter, 1, setter, "", index(flags, "e") ? "1" : "0", index(flags, "c") ? "1" : "0")
}

function remove(o, k, strict,   ok) {
  if (!isobj(o)) o = ob_toobject(o)
  if (EX) return 0
  ok = ob_del(o, k)
  if (!EX && !ok && strict) fail("TypeError", "Cannot delete property '" ob_kn(k) "'")
  return ok
}

function own(o, k) {
  if (!isobj(o)) o = ob_toobject(o)
  if (EX) return 0
  return ob_getown(o, k) ? 1 : 0
}

function has(o, k) {
  if (!isobj(o)) {
    fail("TypeError", "Cannot use 'in' operator to search for '" ob_kn(k) "' in a non-object")
    return 0
  }
  return ob_has(o, k) ? 1 : 0
}

function keys(o, enumOnly, syms,   all, r, i, n, k, f) {
  if (!isobj(o)) o = ob_toobject(o)
  if (EX) return U
  all = ob_ownkeys(o, 1, syms ? 1 : 0)
  if (EX) return U
  if (!enumOnly) return all
  r = array()
  n = ALen[all]
  for (i = 0; i < n; i++) {
    k = ob_el(all, i)
    if (Kind[o] != "Proxy" && Kind[o] != "Module" && (o, k) in Attr) f = Attr[o, k]
    else {
      if (!ob_getown(o, k)) f = ""
      else f = ObF
      if (EX) return U
    }
    if (index(f, "e")) append(r, k)
  }
  return r
}

# OrdinaryHasInstance
function ordinary_hasinstance(c, o,   p, a) {
  if (!ob_isfn(c)) return 0
  if (BoundFn[c]) return instance(o, BoundFn[c])
  if (!isobj(o)) return 0
  p = ob_get(c, str("prototype"), c)
  if (EX) return 0
  if (!isobj(p)) {
    fail("TypeError", "Function has non-object prototype in instanceof check")
    return 0
  }
  for (a = ob_gpo(o); a != NIL; a = ob_gpo(a)) {
    if (EX) return 0
    if (a == p) return 1
  }
  return 0
}

function instance(a, b,   m) {
  if (!isobj(b)) {
    fail("TypeError", "Right-hand side of 'instanceof' is not an object")
    return 0
  }
  m = ob_get(b, W["hasInstance"], b)
  if (EX) return 0
  if (m != U && m != NIL) {
    if (!ob_isfn(m)) {
      fail("TypeError", "Symbol.hasInstance is not a function")
      return 0
    }
    m = truth(invoke(m, b, 1, a))
    return EX ? 0 : m
  }
  if (!ob_isfn(b)) {
    fail("TypeError", "Right-hand side of 'instanceof' is not callable")
    return 0
  }
  return ordinary_hasinstance(b, a)
}

# ------------------------------------------------------- builtins

function object_init(   op, ob, rf, px, f1, f2) {
  op = I[R, "Object.prototype"]
  ob = I[R, "Object"]
  ObImm[op] = 1
  method(ob, "assign", "Object.assign", 2)
  method(ob, "create", "Object.create", 2)
  method(ob, "defineProperties", "Object.defineProperties", 2)
  method(ob, "defineProperty", "Object.defineProperty", 3)
  method(ob, "entries", "Object.entries", 1)
  method(ob, "freeze", "Object.freeze", 1)
  method(ob, "fromEntries", "Object.fromEntries", 1)
  method(ob, "getOwnPropertyDescriptor", "Object.getOwnPropertyDescriptor", 2)
  method(ob, "getOwnPropertyDescriptors", "Object.getOwnPropertyDescriptors", 1)
  method(ob, "getOwnPropertyNames", "Object.getOwnPropertyNames", 1)
  method(ob, "getOwnPropertySymbols", "Object.getOwnPropertySymbols", 1)
  method(ob, "getPrototypeOf", "Object.getPrototypeOf", 1)
  method(ob, "groupBy", "Object.groupBy", 2)
  method(ob, "hasOwn", "Object.hasOwn", 2)
  method(ob, "is", "Object.is", 2)
  method(ob, "isExtensible", "Object.isExtensible", 1)
  method(ob, "isFrozen", "Object.isFrozen", 1)
  method(ob, "isSealed", "Object.isSealed", 1)
  method(ob, "keys", "Object.keys", 1)
  method(ob, "preventExtensions", "Object.preventExtensions", 1)
  method(ob, "seal", "Object.seal", 1)
  method(ob, "setPrototypeOf", "Object.setPrototypeOf", 2)
  method(ob, "values", "Object.values", 1)
  method(op, "hasOwnProperty", "Object.prototype.hasOwnProperty", 1)
  method(op, "isPrototypeOf", "Object.prototype.isPrototypeOf", 1)
  method(op, "propertyIsEnumerable", "Object.prototype.propertyIsEnumerable", 1)
  method(op, "toLocaleString", "Object.prototype.toLocaleString", 0)
  method(op, "toString", "Object.prototype.toString", 0)
  method(op, "valueOf", "Object.prototype.valueOf", 0)
  method(op, "__defineGetter__", "Object.prototype.__defineGetter__", 2)
  method(op, "__defineSetter__", "Object.prototype.__defineSetter__", 2)
  method(op, "__lookupGetter__", "Object.prototype.__lookupGetter__", 1)
  method(op, "__lookupSetter__", "Object.prototype.__lookupSetter__", 1)
  f1 = native("Object.prototype.__proto__.get", "get __proto__", 0)
  f2 = native("Object.prototype.__proto__.set", "set __proto__", 1)
  accessor(op, str("__proto__"), f1, f2, "c")

  rf = obj(op, "Object")
  I[R, "Reflect"] = rf
  global("Reflect", rf)
  method(rf, "apply", "Reflect.apply", 3)
  method(rf, "construct", "Reflect.construct", 2)
  method(rf, "defineProperty", "Reflect.defineProperty", 3)
  method(rf, "deleteProperty", "Reflect.deleteProperty", 2)
  method(rf, "get", "Reflect.get", 2)
  method(rf, "getOwnPropertyDescriptor", "Reflect.getOwnPropertyDescriptor", 2)
  method(rf, "getPrototypeOf", "Reflect.getPrototypeOf", 1)
  method(rf, "has", "Reflect.has", 2)
  method(rf, "isExtensible", "Reflect.isExtensible", 1)
  method(rf, "ownKeys", "Reflect.ownKeys", 1)
  method(rf, "preventExtensions", "Reflect.preventExtensions", 1)
  method(rf, "set", "Reflect.set", 3)
  method(rf, "setPrototypeOf", "Reflect.setPrototypeOf", 2)
  define(rf, W["toStringTag"], str("Reflect"), "c")

  px = native("Proxy", "Proxy", 2)
  I[R, "Proxy"] = px
  global("Proxy", px)
  method(px, "revocable", "Proxy.revocable", 2)
}

function object_call(name, self, argc, base, construct,   pre) {
  pre = substr(name, 1, 6)
  if (pre == "Object") {
    if (name == "Object") return ob_ctor(argc, base, construct)
    if (substr(name, 1, 17) == "Object.prototype.") return ob_proto(substr(name, 18), self, argc, base)
    return ob_stat(substr(name, 8), argc, base)
  }
  if (pre == "Reflec") return ob_reflect(substr(name, 9), argc, base)
  if (pre == "Proxy" || substr(name, 1, 5) == "Proxy") return ob_proxyfn(name, argc, base, construct)
  return 0
}

function ob_ctor(argc, base, construct,   v) {
  v = arg(base, argc, 1)
  if (construct && construct != ActiveFn) return obj(ordinary_proto(construct, "Object.prototype"), "Object")
  if (v == U || v == NIL) return obj(I[R, "Object.prototype"], "Object")
  return ob_toobject(v)
}

function ob_proxyfn(name, argc, base, construct,   a, b, p, rv, r) {
  if (name == "Proxy") {
    if (!construct) return fail("TypeError", "Constructor Proxy requires 'new'")
    return proxy_create(arg(base, argc, 1), arg(base, argc, 2))
  }
  if (name == "Proxy.revocable") {
    p = proxy_create(arg(base, argc, 1), arg(base, argc, 2))
    if (EX) return U
    rv = native("Proxy.revoke", "", 0)
    ObRevokes[rv] = p
    r = obj(I[R, "Object.prototype"], "Object")
    define(r, str("proxy"), p, "wec")
    define(r, str("revoke"), rv, "wec")
    return r
  }
  if (name == "Proxy.revoke") {
    p = ObRevokes[ActiveFn]
    if (p) {
      ObRevokes[ActiveFn] = 0
      PHandler[p] = NIL
      PTarget[p] = NIL
    }
    return U
  }
  return 0
}

# EnumerableOwnProperties: kind 1 keys, 2 values, 3 entries
function ob_enumprops(o, kind,   all, r, i, n, k, f, v, e) {
  all = ob_ownkeys(o, 1, 0)
  if (EX) return U
  r = array()
  n = ALen[all]
  for (i = 0; i < n; i++) {
    k = ob_el(all, i)
    f = ob_getown(o, k)
    if (EX) return U
    if (f && index(ObF, "e")) {
      if (kind == 1) append(r, k)
      else {
        v = ob_get(o, k, o)
        if (EX) return U
        if (kind == 2) append(r, v)
        else {
          e = array()
          append(e, k)
          append(e, v)
          append(r, e)
        }
      }
    }
  }
  return r
}

# DefineProperties: ObPd collects (id,i,field) before applying
function ob_defprops(o, props,   ps, all, n, i, k, f, d, id, out) {
  ps = ob_toobject(props)
  if (EX) return 0
  all = ob_ownkeys(ps, 1, 1)
  if (EX) return 0
  id = ++ObPdn
  n = ALen[all]
  out = 0
  for (i = 0; i < n; i++) {
    k = ob_el(all, i)
    f = ob_getown(ps, k)
    if (EX) return 0
    if (f && index(ObF, "e")) {
      d = ob_get(ps, k, ps)
      if (EX) return 0
      if (!ob_topd(d)) return 0
      out++
      ObPd[id, out, "k"] = k
      ObPd[id, out, "hv"] = ObDhv; ObPd[id, out, "v"] = ObDv
      ObPd[id, out, "hg"] = ObDhg; ObPd[id, out, "g"] = ObDg
      ObPd[id, out, "hs"] = ObDhs; ObPd[id, out, "s"] = ObDs
      ObPd[id, out, "w"] = ObDw; ObPd[id, out, "e"] = ObDe; ObPd[id, out, "c"] = ObDc
    }
  }
  for (i = 1; i <= out; i++) {
    if (!ob_defown(o, ObPd[id, i, "k"], ObPd[id, i, "hv"], ObPd[id, i, "v"], ObPd[id, i, "hg"], ObPd[id, i, "g"], ObPd[id, i, "hs"], ObPd[id, i, "s"], ObPd[id, i, "w"], ObPd[id, i, "e"], ObPd[id, i, "c"])) {
      if (!EX) fail("TypeError", "Cannot redefine property: " ob_kn(ObPd[id, i, "k"]))
      return 0
    }
  }
  return 1
}

# SetIntegrityLevel: level "sealed" or "frozen"; returns 1/0
function ob_setlevel(o, level,   all, n, i, k, f) {
  if (!ob_pe(o) || EX) return 0
  all = ob_ownkeys(o, 1, 1)
  if (EX) return 0
  n = ALen[all]
  for (i = 0; i < n; i++) {
    k = ob_el(all, i)
    if (level == "sealed") {
      if (!ob_defown(o, k, 0, U, 0, U, 0, U, "", "", "0")) { if (!EX) fail("TypeError", "Cannot seal property"); return 0 }
    } else {
      f = ob_getown(o, k)
      if (EX) return 0
      if (f) {
        if (index(ObF, "a")) f = ob_defown(o, k, 0, U, 0, U, 0, U, "", "", "0")
        else f = ob_defown(o, k, 0, U, 0, U, 0, U, "0", "", "0")
        if (EX) return 0
        if (!f) { fail("TypeError", "Cannot freeze property"); return 0 }
      }
    }
  }
  return 1
}

function ob_testlevel(o, level,   ext, all, n, i, k, f) {
  ext = ob_isext(o)
  if (EX) return 0
  if (ext) return 0
  all = ob_ownkeys(o, 1, 1)
  if (EX) return 0
  n = ALen[all]
  for (i = 0; i < n; i++) {
    k = ob_el(all, i)
    f = ob_getown(o, k)
    if (EX) return 0
    if (f) {
      if (index(ObF, "c")) return 0
      if (level == "frozen" && !index(ObF, "a") && index(ObF, "w")) return 0
    }
  }
  return 1
}

function ob_closeiter(it,   ex) {
  ex = EX
  EX = 0
  iter_close(it)
  if (ex) EX = ex
}

function ob_stat(n, argc, base,   a, b, c, o, k, r, i, m, d, f, it, item, kk, vv, cb, idx, lst, ks, grp) {
  a = arg(base, argc, 1)
  if (n == "assign") {
    o = ob_toobject(a)
    if (EX) return U
    for (i = 2; i <= argc; i++) {
      b = arg(base, argc, i)
      if (b == U || b == NIL) continue
      b = ob_toobject(b)
      ks = ob_ownkeys(b, 1, 1)
      if (EX) return U
      m = ALen[ks]
      for (idx = 0; idx < m; idx++) {
        k = ob_el(ks, idx)
        f = ob_getown(b, k)
        if (EX) return U
        if (f && index(ObF, "e")) {
          c = ob_get(b, k, b)
          if (EX) return U
          put(o, k, c, 1)
          if (EX) return U
        }
      }
    }
    return o
  }
  if (n == "create") {
    b = arg(base, argc, 2)
    if (!isobj(a) && a != NIL) return fail("TypeError", "Object prototype may only be an Object or null")
    o = obj(a, "Object")
    if (b != U) {
      ob_defprops(o, b)
      if (EX) return U
    }
    return o
  }
  if (n == "defineProperties") {
    if (!isobj(a)) return fail("TypeError", "Object.defineProperties called on non-object")
    ob_defprops(a, arg(base, argc, 2))
    return EX ? U : a
  }
  if (n == "defineProperty") {
    if (!isobj(a)) return fail("TypeError", "Object.defineProperty called on non-object")
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    if (!ob_topd(arg(base, argc, 3))) return U
    if (!ob_defown(a, k, ObDhv, ObDv, ObDhg, ObDg, ObDhs, ObDs, ObDw, ObDe, ObDc)) {
      if (!EX) fail("TypeError", "Cannot redefine property: " ob_kn(k))
      return U
    }
    return a
  }
  if (n == "keys" || n == "values" || n == "entries") {
    o = ob_toobject(a)
    if (EX) return U
    return ob_enumprops(o, n == "keys" ? 1 : (n == "values" ? 2 : 3))
  }
  if (n == "freeze" || n == "seal") {
    if (!isobj(a)) return a
    if (!ob_setlevel(a, n == "freeze" ? "frozen" : "sealed")) {
      if (!EX) fail("TypeError", "Cannot " n " object")
      return U
    }
    return a
  }
  if (n == "isFrozen" || n == "isSealed") {
    if (!isobj(a)) return TRUE
    r = ob_testlevel(a, n == "isFrozen" ? "frozen" : "sealed")
    return EX ? U : bool(r)
  }
  if (n == "preventExtensions") {
    if (!isobj(a)) return a
    r = ob_pe(a)
    if (EX) return U
    if (!r) return fail("TypeError", "Cannot prevent extensions")
    return a
  }
  if (n == "isExtensible") {
    if (!isobj(a)) return FALSE
    r = ob_isext(a)
    return EX ? U : bool(r)
  }
  if (n == "is") return bool(same(a, arg(base, argc, 2)))
  if (n == "getPrototypeOf") {
    o = ob_toobject(a)
    if (EX) return U
    return ob_gpo(o)
  }
  if (n == "setPrototypeOf") {
    b = arg(base, argc, 2)
    if (a == U || a == NIL) return fail("TypeError", "Object.setPrototypeOf called on null or undefined")
    if (!isobj(b) && b != NIL) return fail("TypeError", "Object prototype may only be an Object or null")
    if (!isobj(a)) return a
    r = ob_spo(a, b)
    if (EX) return U
    if (!r) return fail("TypeError", "Cannot set prototype")
    return a
  }
  if (n == "getOwnPropertyDescriptor") {
    o = ob_toobject(a)
    if (EX) return U
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    f = ob_getown(o, k)
    if (EX) return U
    return f ? ob_fromown() : U
  }
  if (n == "getOwnPropertyDescriptors") {
    o = ob_toobject(a)
    if (EX) return U
    ks = ob_ownkeys(o, 1, 1)
    if (EX) return U
    r = obj(I[R, "Object.prototype"], "Object")
    m = ALen[ks]
    for (idx = 0; idx < m; idx++) {
      k = ob_el(ks, idx)
      f = ob_getown(o, k)
      if (EX) return U
      if (f) define(r, k, ob_fromown(), "wec")
    }
    return r
  }
  if (n == "getOwnPropertyNames" || n == "getOwnPropertySymbols") {
    o = ob_toobject(a)
    if (EX) return U
    return ob_ownkeys(o, n == "getOwnPropertyNames", n == "getOwnPropertySymbols")
  }
  if (n == "hasOwn") {
    o = ob_toobject(a)
    if (EX) return U
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    f = ob_getown(o, k)
    return EX ? U : bool(f)
  }
  if (n == "fromEntries") {
    if (a == U || a == NIL) return fail("TypeError", "Object.fromEntries requires an iterable")
    o = obj(I[R, "Object.prototype"], "Object")
    it = iter_open(a)
    if (EX) return U
    while ((item = iter_step(it)) != 0) {
      if (!isobj(item)) {
        fail("TypeError", "Iterator value is not an entry object")
        ob_closeiter(it)
        return U
      }
      kk = ob_get(item, ob_ixkey(0), item)
      if (!EX) vv = ob_get(item, ob_ixkey(1), item)
      if (!EX) kk = tokey(kk)
      if (!EX) ob_defown(o, kk, 1, vv, 0, U, 0, U, "1", "1", "1")
      if (EX) {
        ob_closeiter(it)
        return U
      }
    }
    return EX ? U : o
  }
  if (n == "groupBy") {
    cb = arg(base, argc, 2)
    if (a == U || a == NIL) return fail("TypeError", "Object.groupBy requires an iterable")
    if (!ob_isfn(cb)) return fail("TypeError", "Object.groupBy callback is not a function")
    o = obj(NIL, "Object")
    it = iter_open(a)
    if (EX) return U
    idx = 0
    while ((item = iter_step(it)) != 0) {
      kk = invoke(cb, U, 2, item, num(idx))
      if (!EX) kk = tokey(kk)
      if (EX) {
        ob_closeiter(it)
        return U
      }
      if (ob_getown_ord(o, kk)) grp = ObV
      else {
        grp = array()
        ob_defown(o, kk, 1, grp, 0, U, 0, U, "1", "1", "1")
      }
      append(grp, item)
      idx++
    }
    return EX ? U : o
  }
  return 0
}

function ob_tag(o,   kd) {
  if (isarray(o)) return "Array"
  if (EX) return ""
  kd = Kind[o]
  if (kd == "Arguments") return kd
  if (ob_isfn(o)) return "Function"
  if (kd == "Error" || kd == "Boolean" || kd == "Number" || kd == "String" || kd == "Date" || kd == "RegExp") return kd
  return "Object"
}

function ob_proto(n, self, argc, base,   a, o, k, f, r, v, d, kd, tag) {
  a = arg(base, argc, 1)
  if (n == "hasOwnProperty") {
    k = tokey(a)
    if (EX) return U
    o = ob_toobject(self)
    if (EX) return U
    f = ob_getown(o, k)
    return EX ? U : bool(f)
  }
  if (n == "isPrototypeOf") {
    if (!isobj(a)) return FALSE
    o = ob_toobject(self)
    if (EX) return U
    for (v = ob_gpo(a); v != NIL; v = ob_gpo(v)) {
      if (EX) return U
      if (v == o) return TRUE
    }
    return EX ? U : FALSE
  }
  if (n == "propertyIsEnumerable") {
    k = tokey(a)
    if (EX) return U
    o = ob_toobject(self)
    if (EX) return U
    f = ob_getown(o, k)
    if (EX) return U
    return bool(f && index(ObF, "e"))
  }
  if (n == "toLocaleString") {
    f = get(self, str("toString"))
    if (EX) return U
    if (!ob_isfn(f)) return fail("TypeError", "toString is not a function")
    return invoke(f, self, 0)
  }
  if (n == "valueOf") return ob_toobject(self)
  if (n == "toString") {
    if (self == U) return str("[object Undefined]")
    if (self == NIL) return str("[object Null]")
    o = ob_toobject(self)
    tag = ob_tag(o)
    if (EX) return U
    v = ob_get(o, W["toStringTag"], o)
    if (EX) return U
    if (T[v] == "string") tag = text(v)
    return str("[object " tag "]")
  }
  if (n == "__proto__.get") {
    o = ob_toobject(self)
    if (EX) return U
    return ob_gpo(o)
  }
  if (n == "__proto__.set") {
    if (self == U || self == NIL) return fail("TypeError", "Object.prototype.__proto__ called on null or undefined")
    if (!isobj(a) && a != NIL) return U
    if (!isobj(self)) return U
    f = ob_spo(self, a)
    if (EX) return U
    if (!f) return fail("TypeError", "Cannot set prototype")
    return U
  }
  if (n == "__defineGetter__" || n == "__defineSetter__") {
    o = ob_toobject(self)
    if (EX) return U
    d = arg(base, argc, 2)
    if (!ob_isfn(d)) return fail("TypeError", "accessor is not a function")
    k = tokey(a)
    if (EX) return U
    if (n == "__defineGetter__") f = ob_defown(o, k, 0, U, 1, d, 0, U, "", "1", "1")
    else f = ob_defown(o, k, 0, U, 0, U, 1, d, "", "1", "1")
    if (EX) return U
    if (!f) return fail("TypeError", "Cannot define accessor property")
    return U
  }
  if (n == "__lookupGetter__" || n == "__lookupSetter__") {
    o = ob_toobject(self)
    if (EX) return U
    k = tokey(a)
    if (EX) return U
    while (o != NIL) {
      f = ob_getown(o, k)
      if (EX) return U
      if (f) {
        if (!index(ObF, "a")) return U
        return (n == "__lookupGetter__") ? ObG : ObS
      }
      o = ob_gpo(o)
      if (EX) return U
    }
    return U
  }
  return 0
}

function ob_reflect(n, argc, base,   a, b, c, k, r, f, l, nt, o) {
  a = arg(base, argc, 1)
  if (n == "apply") {
    if (!ob_isfn(a)) return fail("TypeError", "Reflect.apply target is not callable")
    l = ob_list(arg(base, argc, 3), 0)
    if (EX) return U
    return ob_apply(a, arg(base, argc, 2), l, 0, 0)
  }
  if (n == "construct") {
    nt = (argc >= 3) ? arg(base, argc, 3) : a
    if (!isctor(a)) return fail("TypeError", "Reflect.construct target is not a constructor")
    if (!isctor(nt)) return fail("TypeError", "Reflect.construct newTarget is not a constructor")
    l = ob_list(arg(base, argc, 2), 0)
    if (EX) return U
    return ob_apply(a, U, l, 1, nt)
  }
  if (!isobj(a)) return fail("TypeError", "Reflect." n " called on non-object")
  if (n == "defineProperty") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    if (!ob_topd(arg(base, argc, 3))) return U
    r = ob_defown(a, k, ObDhv, ObDv, ObDhg, ObDg, ObDhs, ObDs, ObDw, ObDe, ObDc)
    return EX ? U : bool(r)
  }
  if (n == "deleteProperty") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    r = ob_del(a, k)
    return EX ? U : bool(r)
  }
  if (n == "get") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    return ob_get(a, k, (argc >= 3) ? arg(base, argc, 3) : a)
  }
  if (n == "getOwnPropertyDescriptor") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    f = ob_getown(a, k)
    if (EX) return U
    return f ? ob_fromown() : U
  }
  if (n == "getPrototypeOf") return ob_gpo(a)
  if (n == "has") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    r = ob_has(a, k)
    return EX ? U : bool(r)
  }
  if (n == "isExtensible") {
    r = ob_isext(a)
    return EX ? U : bool(r)
  }
  if (n == "ownKeys") return ob_ownkeys(a, 1, 1)
  if (n == "preventExtensions") {
    r = ob_pe(a)
    return EX ? U : bool(r)
  }
  if (n == "set") {
    k = tokey(arg(base, argc, 2))
    if (EX) return U
    r = ob_set(a, k, arg(base, argc, 3), (argc >= 4) ? arg(base, argc, 4) : a)
    return EX ? U : bool(r)
  }
  if (n == "setPrototypeOf") {
    b = arg(base, argc, 2)
    if (!isobj(b) && b != NIL) return fail("TypeError", "Object prototype may only be an Object or null")
    r = ob_spo(a, b)
    return EX ? U : bool(r)
  }
  return 0
}

# call fn with the elements of JS array arr through the VM's unbounded stack slice;
# construct: nt is the new.target
function ob_apply(fn, rcv, arr, construct, nt,   n, i, base, r) {
  n = ALen[arr]
  base = SP
  SP += n
  for (i = 0; i < n; i++) S[base + i + 1] = ob_el(arr, i)
  r = vm_apply(fn, rcv, base, n, construct ? nt : 0)
  SP = base
  return r
}
