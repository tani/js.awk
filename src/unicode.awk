# unicode.awk - pure-AWK Unicode 17 data access, casing, normalization and
# canonical-equivalence collation.  No host process is used.  All tables live
# in src/data_ucd.awk and are loaded lazily on first use.  Arrays are flat and
# every function is POSIX AWK (mawk 1.3.4 and gawk --posix).
#
# Public API:
#   ucd_idranges(kind)          "start"|"continue" -> "lo-hi lo-hi ..." hex
#   ucd_rxprop(name, value)     -> decimal comma ranges, "\001" if unknown
#   ucd_rxstr(name)             -> UTF-16 hex elements comma separated, "\001" if unknown
#   ucd_rxclose(mode, set)      -> decimal range set closed under case, sorted/merged
#   ucd_case_convert(kind, hex) -> lowercase hex UTF-16 ("upper"|"lower")
#   ucd_normalize(form, hex)    -> lowercase hex UTF-16 (NFC/NFD/NFKC/NFKD)
#   ucd_collate(hex1, hex2)     -> "-1"|"0"|"1" (NFD + code point order)

# ---------------------------------------------------------------- scalar helpers

function ucd_x_hexnum(h,   i, n, v, d, c) {
  n = length(h); v = 0
  for (i = 1; i <= n; i++) {
    c = substr(h, i, 1)
    d = index("0123456789abcdef", c) - 1
    if (d < 0) d = index("0123456789ABCDEF", c) - 1
    if (d < 0) return -1
    v = v * 16 + d
  }
  return v
}

function ucd_x_decnum(s,   i, n, v, d, c) {
  n = length(s)
  if (n == 0) return -1
  v = 0
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    d = index("0123456789", c) - 1
    if (d < 0) return -1
    v = v * 10 + d
  }
  return v
}

function ucd_x_lowerhex(h,   i, n, c, r, p) {
  n = length(h)
  for (i = 1; i <= n; i++) {
    c = substr(h, i, 1)
    p = index("ABCDEFGHIJKLMNOPQRSTUVWXYZ", c)
    if (p > 0) c = substr("abcdefghijklmnopqrstuvwxyz", p, 1)
    r = r c
  }
  return r
}

function ucd_x_hex4(u) {
  return sprintf("%04x", u)
}

function ucd_x_hexcp(cp) {
  if (cp < 65536) return sprintf("%04x", cp)
  cp -= 65536
  return sprintf("%04x%04x", 55296 + int(cp / 1024), 56320 + (cp % 1024))
}

# Decode a UTF-16 hex string into arr[1..n], joining valid surrogate pairs and
# preserving lone surrogates.  Returns n, or -1 for malformed hex.
function ucd_x_decode_into(hx, arr,   n, i, u, v, k) {
  if ((length(hx) % 4) != 0) return -1
  n = length(hx) / 4; k = 0; i = 1
  while (i <= n) {
    u = ucd_x_hexnum(substr(hx, i * 4 - 3, 4))
    if (u < 0) return -1
    if (u >= 55296 && u <= 56319 && i < n) {
      v = ucd_x_hexnum(substr(hx, i * 4 + 1, 4))
      if (v < 0) return -1
      if (v >= 56320 && v <= 57343) { u = (u - 55296) * 1024 + (v - 56320) + 65536; i++ }
    }
    arr[++k] = u
    i++
  }
  return k
}

# ---------------------------------------------------------------- identifier ranges

function ucd_x_load_ids(   b, n, i, p, k) {
  UCD_ids_loaded = 1
  b = ucd_d_ids()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    p = index(UCD_sp[i], "=")
    if (p > 0) {
      k = substr(UCD_sp[i], 1, p - 1)
      UCD_ids_map[k] = substr(UCD_sp[i], p + 1)
    }
  }
}

function ucd_idranges(kind) {
  if (!UCD_ids_loaded) ucd_x_load_ids()
  if (kind in UCD_ids_map) return UCD_ids_map[kind]
  return "\001"
}

# ---------------------------------------------------------------- regexp properties

function ucd_x_load_props(   b, n, i, p, k, id) {
  UCD_prop_loaded = 1
  b = ucd_d_prop_ranges()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    p = index(UCD_sp[i], "=")
    if (p > 0) {
      id = substr(UCD_sp[i], 1, p - 1) + 0
      UCD_prange[id] = substr(UCD_sp[i], p + 1)
    }
  }
  b = ucd_d_prop_keys()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    p = index(UCD_sp[i], "=")
    if (p > 0) {
      k = substr(UCD_sp[i], 1, p - 1)
      UCD_pmap[k] = substr(UCD_sp[i], p + 1) + 0
    }
  }
}

function ucd_rxprop(name, value,   key) {
  if (!UCD_prop_loaded) ucd_x_load_props()
  if (name == "General_Category" || name == "gc") key = "gc:" value
  else if (name == "Script" || name == "sc") key = "sc:" value
  else if (name == "Script_Extensions" || name == "scx") key = "scx:" value
  else if (value == "") key = "bin:" name
  else return "\001"
  if (key in UCD_pmap) return UCD_prange[UCD_pmap[key]]
  return "\001"
}

function ucd_x_load_rxstr(   b, n, i, p, k) {
  UCD_rxstr_loaded = 1
  b = ucd_d_rxstr()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    p = index(UCD_sp[i], "=")
    if (p > 0) {
      k = substr(UCD_sp[i], 1, p - 1)
      UCD_strmap[k] = substr(UCD_sp[i], p + 1)
    }
  }
}

function ucd_rxstr(name) {
  if (!UCD_rxstr_loaded) ucd_x_load_rxstr()
  if (name in UCD_strmap) return UCD_strmap[name]
  return "\001"
}

# ---------------------------------------------------------------- decimal range helpers

# Parse and normalize a decimal "lo-hi,lo-hi" set into lo[1..n], hi[1..n].
# Returns n (0 for empty), or -1 for malformed input.
function ucd_x_parse_ranges(set, lo, hi,   n, i, part, dash, a, b, cnt, j, vlo, vhi, m) {
  cnt = 0
  if (set == "") return 0
  n = split(set, UCD_rs, ",")
  for (i = 1; i <= n; i++) {
    part = UCD_rs[i]
    if (part == "") return -1
    dash = index(part, "-")
    if (dash > 0) {
      a = ucd_x_decnum(substr(part, 1, dash - 1))
      b = ucd_x_decnum(substr(part, dash + 1))
    } else {
      a = ucd_x_decnum(part)
      b = a
    }
    if (a < 0 || b < 0 || a > b || b > 1114111) return -1
    cnt++
    lo[cnt] = a; hi[cnt] = b
  }
  for (i = 2; i <= cnt; i++) {
    vlo = lo[i]; vhi = hi[i]; j = i - 1
    while (j >= 1 && lo[j] > vlo) { lo[j + 1] = lo[j]; hi[j + 1] = hi[j]; j-- }
    lo[j + 1] = vlo; hi[j + 1] = vhi
  }
  m = 0
  for (i = 1; i <= cnt; i++) {
    if (m > 0 && lo[i] <= hi[m] + 1) {
      if (hi[i] > hi[m]) hi[m] = hi[i]
    } else {
      m++
      lo[m] = lo[i]; hi[m] = hi[i]
    }
  }
  return m
}

# ---------------------------------------------------------------- case closure

function ucd_x_load_close(mode,   b, n, i, m, j, cid, cp) {
  UCD_cl_loaded[mode] = 1
  if (mode == "0") b = ucd_d_close0()
  else b = ucd_d_close1()
  n = split(b, UCD_sp, ";")
  if (b == "") n = 0
  UCD_cl_n[mode] = n
  for (i = 1; i <= n; i++) {
    cid = i
    m = split(UCD_sp[i], UCD_sp2, ",")
    UCD_cl_nmem[mode, cid] = m
    for (j = 1; j <= m; j++) {
      cp = UCD_sp2[j] + 0
      UCD_cl_mem[mode, cid, j] = cp
      UCD_cl_owner[mode, cp] = cid
    }
  }
}

function ucd_rxclose(mode, set,   n, i, j, cid, cp, lo, hi, mark, addn, m, hit, v, outn, ilo, ihi, r) {
  if (mode != "0" && mode != "1") return "\001"
  if (set == "") return ""
  if (!(mode in UCD_cl_loaded)) ucd_x_load_close(mode)
  n = ucd_x_parse_ranges(set, UCD_inlo, UCD_inhi)
  if (n < 0) return "\001"
  if (n == 0) return ""

  UCD_cl_run++
  mark = UCD_cl_run
  addn = 0
  for (i = 1; i <= n; i++) {
    lo = UCD_inlo[i]; hi = UCD_inhi[i]
    if ((hi - lo + 1) <= 512) {
      for (cp = lo; cp <= hi; cp++) {
        if ((mode, cp) in UCD_cl_owner) {
          cid = UCD_cl_owner[mode, cp]
          if (UCD_cl_used[mode, cid] != mark) {
            UCD_cl_used[mode, cid] = mark
            m = UCD_cl_nmem[mode, cid]
            for (j = 1; j <= m; j++) UCD_add[++addn] = UCD_cl_mem[mode, cid, j]
          }
        }
      }
    } else {
      for (cid = 1; cid <= UCD_cl_n[mode]; cid++) {
        if (UCD_cl_used[mode, cid] == mark) continue
        m = UCD_cl_nmem[mode, cid]; hit = 0
        for (j = 1; j <= m; j++) {
          cp = UCD_cl_mem[mode, cid, j]
          if (cp >= lo && cp <= hi) { hit = 1; break }
        }
        if (hit) {
          UCD_cl_used[mode, cid] = mark
          for (j = 1; j <= m; j++) UCD_add[++addn] = UCD_cl_mem[mode, cid, j]
        }
      }
    }
  }

  # Sort added points and merge them with the already-normalized input ranges.
  for (i = 2; i <= addn; i++) {
    v = UCD_add[i]; j = i - 1
    while (j >= 1 && UCD_add[j] > v) { UCD_add[j + 1] = UCD_add[j]; j-- }
    UCD_add[j + 1] = v
  }
  outn = 0
  i = 1; j = 1
  while (i <= n || j <= addn) {
    if (j > addn || (i <= n && UCD_inlo[i] <= UCD_add[j])) {
      ilo = UCD_inlo[i]; ihi = UCD_inhi[i]; i++
    } else {
      ilo = UCD_add[j]; ihi = UCD_add[j]; j++
    }
    if (outn > 0 && ilo <= UCD_outhi[outn] + 1) {
      if (ihi > UCD_outhi[outn]) UCD_outhi[outn] = ihi
    } else {
      outn++
      UCD_outlo[outn] = ilo; UCD_outhi[outn] = ihi
    }
  }
  r = ""
  for (i = 1; i <= outn; i++) {
    if (i > 1) r = r ","
    r = r UCD_outlo[i] "-" UCD_outhi[i]
  }
  return r
}

# ---------------------------------------------------------------- casing

function ucd_x_load_simple(   b, n, i, cp) {
  UCD_simple_loaded = 1
  b = ucd_d_simple_case()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    split(UCD_sp[i], UCD_sp2, ":")
    cp = UCD_sp2[1] + 0
    UCD_sim_up[cp] = UCD_sp2[2] + 0
    UCD_sim_lo[cp] = UCD_sp2[3] + 0
  }
}

function ucd_x_load_special(   b, n, i, cp) {
  UCD_special_loaded = 1
  b = ucd_d_special_case()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    split(UCD_sp[i], UCD_sp2, ":")
    cp = UCD_sp2[1] + 0
    UCD_spe_lo[cp] = UCD_sp2[2]
    UCD_spe_up[cp] = UCD_sp2[3]
    UCD_spe_final[cp] = UCD_sp2[4] + 0
  }
}

function ucd_x_load_range_set(name, blob,   n, i, part, dash) {
  UCD_rgt_n[name] = 0
  if (blob == "") return
  n = split(blob, UCD_sp, ",")
  UCD_rgt_n[name] = n
  for (i = 1; i <= n; i++) {
    part = UCD_sp[i]
    dash = index(part, "-")
    if (dash > 0) {
      UCD_rgt_lo[name, i] = substr(part, 1, dash - 1) + 0
      UCD_rgt_hi[name, i] = substr(part, dash + 1) + 0
    } else {
      UCD_rgt_lo[name, i] = part + 0
      UCD_rgt_hi[name, i] = part + 0
    }
  }
}

function ucd_x_load_case_ctx(   b1, b2) {
  UCD_case_ctx_loaded = 1
  b1 = ucd_d_cased()
  b2 = ucd_d_caseignorable()
  ucd_x_load_range_set("Cased", b1)
  ucd_x_load_range_set("CaseIgnorable", b2)
}

function ucd_x_in_range_set(name, cp,   n, lo, hi, mid) {
  n = UCD_rgt_n[name]; lo = 1; hi = n
  while (lo <= hi) {
    mid = int((lo + hi) / 2)
    if (cp < UCD_rgt_lo[name, mid]) hi = mid - 1
    else if (cp > UCD_rgt_hi[name, mid]) lo = mid + 1
    else return 1
  }
  return 0
}

# Final_Sigma context for the code point at 1-based position idx of UCD_dc[1..n].
function ucd_x_final_sigma(idx, n,   j, before, after, cp) {
  if (!UCD_case_ctx_loaded) ucd_x_load_case_ctx()
  before = 0; after = 0
  j = idx - 1
  while (j >= 1) {
    cp = UCD_dc[j]
    if (ucd_x_in_range_set("CaseIgnorable", cp)) { j--; continue }
    before = ucd_x_in_range_set("Cased", cp)
    break
  }
  j = idx + 1
  while (j <= n) {
    cp = UCD_dc[j]
    if (ucd_x_in_range_set("CaseIgnorable", cp)) { j++; continue }
    after = ucd_x_in_range_set("Cased", cp)
    break
  }
  return before && !after
}

function ucd_case_convert(kind, hexU,   n, i, cp, allasc, r, rest, p, tok, m) {
  if (kind != "upper" && kind != "lower") return "\001"
  n = ucd_x_decode_into(hexU, UCD_dc)
  if (n < 0) return "\001"
  if (n == 0) return ""
  allasc = 1
  for (i = 1; i <= n; i++) if (UCD_dc[i] >= 128) { allasc = 0; break }
  if (allasc) {
    r = ""
    for (i = 1; i <= n; i++) {
      cp = UCD_dc[i]
      if (kind == "upper" && cp >= 97 && cp <= 122) cp -= 32
      else if (kind == "lower" && cp >= 65 && cp <= 90) cp += 32
      r = r ucd_x_hexcp(cp)
    }
    return r
  }
  if (!UCD_simple_loaded) ucd_x_load_simple()
  if (!UCD_special_loaded) ucd_x_load_special()
  r = ""
  for (i = 1; i <= n; i++) {
    cp = UCD_dc[i]
    if (cp in UCD_spe_final) {
      if (kind == "upper") {
        rest = UCD_spe_up[cp]
        if (rest == "-" || rest == "") r = r ucd_x_hexcp(cp)
        else {
          while (rest != "") {
            p = index(rest, ".")
            if (p > 0) { tok = substr(rest, 1, p - 1); rest = substr(rest, p + 1) }
            else { tok = rest; rest = "" }
            r = r ucd_x_hexcp(tok + 0)
          }
        }
      } else if (UCD_spe_final[cp] && !ucd_x_final_sigma(i, n)) {
        if ((cp in UCD_sim_lo) && UCD_sim_lo[cp] != 0) r = r ucd_x_hexcp(UCD_sim_lo[cp])
        else r = r ucd_x_hexcp(cp)
      } else {
        rest = UCD_spe_lo[cp]
        if (rest == "-" || rest == "") r = r ucd_x_hexcp(cp)
        else {
          while (rest != "") {
            p = index(rest, ".")
            if (p > 0) { tok = substr(rest, 1, p - 1); rest = substr(rest, p + 1) }
            else { tok = rest; rest = "" }
            r = r ucd_x_hexcp(tok + 0)
          }
        }
      }
    } else if (cp in UCD_sim_up) {
      if (kind == "upper") { m = UCD_sim_up[cp]; if (m != 0) cp = m }
      else { m = UCD_sim_lo[cp]; if (m != 0) cp = m }
      r = r ucd_x_hexcp(cp)
    } else {
      r = r ucd_x_hexcp(cp)
    }
  }
  return r
}

# ---------------------------------------------------------------- normalization

function ucd_x_load_ccc(   b, n, i, p) {
  UCD_ccc_loaded = 1
  b = ucd_d_ccc()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    p = index(UCD_sp[i], ":")
    if (p > 0) UCD_ccc[substr(UCD_sp[i], 1, p - 1) + 0] = substr(UCD_sp[i], p + 1) + 0
  }
}

function ucd_x_load_decomp(   b, n, i, e, p1, p2, cp) {
  UCD_decomp_loaded = 1
  b = ucd_d_decomp()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    e = UCD_sp[i]
    p1 = index(e, ":")
    cp = substr(e, 1, p1 - 1) + 0
    e = substr(e, p1 + 1)
    p2 = index(e, ":")
    UCD_dec_flag[cp] = substr(e, 1, p2 - 1)
    UCD_dec_seq[cp] = substr(e, p2 + 1)
  }
}

function ucd_x_load_comp(   b, n, i, e, p1, p2, a, bb, c) {
  UCD_comp_loaded = 1
  b = ucd_d_comp()
  n = split(b, UCD_sp, ";")
  for (i = 1; i <= n; i++) {
    e = UCD_sp[i]
    p1 = index(e, ":"); a = substr(e, 1, p1 - 1) + 0; e = substr(e, p1 + 1)
    p2 = index(e, ":"); bb = substr(e, 1, p2 - 1) + 0; c = substr(e, p2 + 1) + 0
    UCD_comp[a, bb] = c
  }
}

function ucd_x_ccc(cp) {
  if (cp in UCD_ccc) return UCD_ccc[cp]
  return 0
}

# Recursively append the full canonical (compat=0) or compatibility
# (compat=1) decomposition of cp to UCD_dc2.
function ucd_x_decomp(cp, compat,   si, t, flag, rest, p, tok) {
  if (cp >= 44032 && cp <= 55203) {
    si = cp - 44032
    UCD_dc2[++UCD_dn2] = 4352 + int(si / 588)
    UCD_dc2[++UCD_dn2] = 4449 + int((si % 588) / 28)
    t = si % 28
    if (t != 0) UCD_dc2[++UCD_dn2] = 4519 + t
    return
  }
  if (cp in UCD_dec_seq) {
    flag = UCD_dec_flag[cp]
    if (compat || flag == "c") {
      rest = UCD_dec_seq[cp]
      while (rest != "") {
        p = index(rest, ".")
        if (p > 0) { tok = substr(rest, 1, p - 1); rest = substr(rest, p + 1) }
        else { tok = rest; rest = "" }
        ucd_x_decomp(tok + 0, compat)
      }
      return
    }
  }
  UCD_dc2[++UCD_dn2] = cp
}

# Stable canonical ordering by combining class.
function ucd_x_canon_order(   i, j, v, c, c2) {
  for (i = 2; i <= UCD_dn2; i++) {
    v = UCD_dc2[i]; c = ucd_x_ccc(v)
    if (c == 0) continue
    j = i - 1
    while (j >= 1) {
      c2 = ucd_x_ccc(UCD_dc2[j])
      if (c2 <= c) break
      UCD_dc2[j + 1] = UCD_dc2[j]
      j--
    }
    UCD_dc2[j + 1] = v
  }
}

function ucd_x_compose(a, bb,   key) {
  if (a >= 4352 && a <= 4370 && bb >= 4449 && bb <= 4469)
    return 44032 + (a - 4352) * 588 + (bb - 4449) * 28
  if (a >= 44032 && a <= 55203 && ((a - 44032) % 28) == 0 && bb >= 4520 && bb <= 4546)
    return a + (bb - 4519)
  if (!UCD_comp_loaded) ucd_x_load_comp()
  key = a SUBSEP bb
  if (key in UCD_comp) return UCD_comp[key]
  return 0
}

function ucd_normalize(form, hexU,   n, i, cp, allasc, compat, compose, r, starter_idx, last_cc, cc, comp) {
  if (form != "NFC" && form != "NFD" && form != "NFKC" && form != "NFKD") return "\001"
  n = ucd_x_decode_into(hexU, UCD_dc)
  if (n < 0) return "\001"
  if (n == 0) return ""
  allasc = 1
  for (i = 1; i <= n; i++) if (UCD_dc[i] >= 128) { allasc = 0; break }
  if (allasc) return ucd_x_lowerhex(hexU)
  compat = (form == "NFKD" || form == "NFKC")
  compose = (form == "NFC" || form == "NFKC")
  if (!UCD_ccc_loaded) ucd_x_load_ccc()
  if (!UCD_decomp_loaded) ucd_x_load_decomp()
  UCD_dn2 = 0
  for (i = 1; i <= n; i++) ucd_x_decomp(UCD_dc[i], compat)
  ucd_x_canon_order()
  if (!compose) {
    r = ""
    for (i = 1; i <= UCD_dn2; i++) r = r ucd_x_hexcp(UCD_dc2[i])
    return r
  }
  UCD_ocn = 0; starter_idx = 0; last_cc = 0
  for (i = 1; i <= UCD_dn2; i++) {
    cp = UCD_dc2[i]; cc = ucd_x_ccc(cp)
    if (starter_idx > 0 && (last_cc < cc || last_cc == 0)) {
      comp = ucd_x_compose(UCD_oc[starter_idx], cp)
      if (comp != 0) { UCD_oc[starter_idx] = comp; continue }
    }
    UCD_oc[++UCD_ocn] = cp
    if (cc == 0) { starter_idx = UCD_ocn; last_cc = 0 }
    else last_cc = cc
  }
  r = ""
  for (i = 1; i <= UCD_ocn; i++) r = r ucd_x_hexcp(UCD_oc[i])
  return r
}

# ---------------------------------------------------------------- collation

function ucd_collate(hex1, hex2,   h1, h2, n1, n2, i) {
  h1 = ucd_normalize("NFD", hex1)
  if (h1 == "\001") return "\001"
  h2 = ucd_normalize("NFD", hex2)
  if (h2 == "\001") return "\001"
  n1 = ucd_x_decode_into(h1, UCD_c1)
  n2 = ucd_x_decode_into(h2, UCD_c2)
  for (i = 1; i <= n1 && i <= n2; i++) {
    if (UCD_c1[i] < UCD_c2[i]) return "-1"
    if (UCD_c1[i] > UCD_c2[i]) return "1"
  }
  if (n1 < n2) return "-1"
  if (n1 > n2) return "1"
  return "0"
}
