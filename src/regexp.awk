# regexp.awk - ECMAScript regular expressions: pattern compiler, backtracking matcher,
# RegExp builtins and the String methods that dispatch through Symbol.match & co.
#
# Pipeline: pattern (UTF-16 code units, or code points under u/v) -> AST (rx_n* arrays) ->
# instruction stream (rx_op/rx_a/rx_b/rx_c/rx_d indexed by global pc) -> rx_run() executes it with an
# explicit backtrack stack (rx_sk/rx_s1/rx_s2/rx_s3).  Character sets are canonical range strings
# "lo-hi,lo-hi" (sorted, merged); v-mode string sets are "<c.c.c><c.c>" lists.  Case-insensitive
# sets are closed under case equivalence at compile time (host verb RXCLOSE), so matching never
# canonicalizes a class test.  Unicode property data comes from the host (RXPROP/RXSTR).
# Private state is prefixed rx_; RxSrc/RxFlg/RxLegacy hold per-object slots.

# ---------------------------------------------------------------- boot and tables

function rx_boot(   i, s, n, w) {
  if (rx_ready) return
  rx_ready = 1
  s = "0123456789abcdef"
  for (i = 0; i < 16; i++) { rx_hd[substr(s, i + 1, 1)] = i; rx_hc[i] = substr(s, i + 1, 1) }
  rx_hd["A"] = 10; rx_hd["B"] = 11; rx_hd["C"] = 12; rx_hd["D"] = 13; rx_hd["E"] = 14; rx_hd["F"] = 15
  rx_DIGIT = "48-57"
  rx_WORD = "48-57,65-90,95-95,97-122"
  rx_SPACE = "9-13,32-32,160-160,5760-5760,8192-8202,8232-8233,8239-8239,8287-8287,12288-12288,65279-65279"
  rx_ALL = "0-1114111"
  # opcodes
  rx_CHAR = 1; rx_ANY = 2; rx_CLASS = 3; rx_SPLIT = 4; rx_JMP = 5; rx_BOL = 6; rx_EOL = 7
  rx_WORDB = 8; rx_NWORDB = 9; rx_BREF = 10; rx_LOOK = 11; rx_LOOKEND = 12; rx_SETREG = 13
  rx_LOOPG = 14; rx_LOOPL = 15; rx_LOOPEND = 16; rx_CLEAR = 17; rx_SETPOS = 18; rx_GSTART = 19
  rx_GEND = 20; rx_SIMPLE = 21; rx_MATCH = 22; rx_BEGIN = 23; rx_END = 24; rx_ENDNL = 25
  # ES binary properties: name or alias -> canonical name
  n = split("ASCII ASCII_Hex_Digit/AHex Alphabetic/Alpha Any Assigned Bidi_Control/Bidi_C Bidi_Mirrored/Bidi_M Case_Ignorable/CI Cased Changes_When_Casefolded/CWCF Changes_When_Casemapped/CWCM Changes_When_Lowercased/CWL Changes_When_NFKC_Casefolded/CWKCF Changes_When_Titlecased/CWT Changes_When_Uppercased/CWU Dash Default_Ignorable_Code_Point/DI Deprecated/Dep Diacritic/Dia Emoji Emoji_Component/EComp Emoji_Modifier/EMod Emoji_Modifier_Base/EBase Emoji_Presentation/EPres Extended_Pictographic/ExtPict Extender/Ext Grapheme_Base/Gr_Base Grapheme_Extend/Gr_Ext Hex_Digit/Hex IDS_Binary_Operator/IDSB IDS_Trinary_Operator/IDST ID_Continue/IDC ID_Start/IDS Ideographic/Ideo Join_Control/Join_C Logical_Order_Exception/LOE Lowercase/Lower Math Noncharacter_Code_Point/NChar Pattern_Syntax/Pat_Syn Pattern_White_Space/Pat_WS Quotation_Mark/QMark Radical Regional_Indicator/RI Sentence_Terminal/STerm Soft_Dotted/SD Terminal_Punctuation/Term Unified_Ideograph/UIdeo Uppercase/Upper Variation_Selector/VS White_Space/space XID_Continue/XIDC XID_Start/XIDS", w, " ")
  for (i = 1; i <= n; i++) {
    s = w[i]
    if (index(s, "/")) { rx_bin[substr(s, 1, index(s, "/") - 1)] = substr(s, 1, index(s, "/") - 1); rx_bin[substr(s, index(s, "/") + 1)] = substr(s, 1, index(s, "/") - 1) }
    else rx_bin[s] = s
  }
  n = split("Basic_Emoji Emoji_Keycap_Sequence RGI_Emoji RGI_Emoji_Flag_Sequence RGI_Emoji_Modifier_Sequence RGI_Emoji_Tag_Sequence RGI_Emoji_ZWJ_Sequence", w, " ")
  for (i = 1; i <= n; i++) rx_strprop[w[i]] = 1
  n = split("hasIndices global ignoreCase multiline dotAll unicode unicodeSets sticky", w, " ")
  for (i = 1; i <= n; i++) { rx_fnm[i] = w[i]; rx_fch[w[i]] = substr("dgimsuvy", i, 1) }
  rx_pcn = 0; rx_nprog = 0; rx_clN = 0; rx_ncls = 0; rx_ls = 0; rx_depth = 0
}

# Hex string of a JS string value.
function rx_h(id) {
  return str_hex(id)
}

# Code unit value of a four-digit lowercase hex string.
function rx_unit(h) {
  if (!(h in rx_uc)) rx_uc[h] = ((rx_hd[substr(h, 1, 1)] * 16 + rx_hd[substr(h, 2, 1)]) * 16 + rx_hd[substr(h, 3, 1)]) * 16 + rx_hd[substr(h, 4, 1)]
  return rx_uc[h]
}

function rx_hex4(u) {
  return rx_hc[int(u / 4096)] rx_hc[int(u / 256) % 16] rx_hc[int(u / 16) % 16] rx_hc[u % 16]
}

# Hex UTF-16 of one code point.
function rx_cphex(cp) {
  if (cp < 65536) return rx_hex4(cp)
  cp -= 65536
  return rx_hex4(55296 + int(cp / 1024)) rx_hex4(56320 + cp % 1024)
}

# Load a string's code units into rx_u[1..rx_n] (cached by string id).
function rx_load(sid,   h, n, i) {
  if (rx_ls == sid) return
  h = rx_h(sid); n = length(h) / 4
  for (i = 1; i <= n; i++) rx_u[i] = rx_unit(substr(h, i * 4 - 3, 4))
  rx_n = n; rx_ls = sid
}

# ---------------------------------------------------------------- range sets

# Parse "a-b,c-d" into arrays lo/hi; returns the count.
function rx_rparse(s, lo, hi,   n, i, p) {
  if (s == "") return 0
  n = split(s, rx_pt, ",")
  for (i = 1; i <= n; i++) {
    p = index(rx_pt[i], "-")
    lo[i] = substr(rx_pt[i], 1, p - 1) + 0; hi[i] = substr(rx_pt[i], p + 1) + 0
  }
  return n
}

# Sort (shell sort) ranges by lower bound.
function rx_rsort(lo, hi, n,   gap, i, j, tl, th) {
  for (gap = int(n / 2); gap > 0; gap = int(gap / 2))
    for (i = gap + 1; i <= n; i++) {
      tl = lo[i]; th = hi[i]
      for (j = i; j > gap && lo[j - gap] > tl; j -= gap) { lo[j] = lo[j - gap]; hi[j] = hi[j - gap] }
      lo[j] = tl; hi[j] = th
    }
}

# Normalize: sort and merge touching ranges.
function rx_rnorm(s,   n, i, k, out, sorted, cl, ch) {
  if (s == "") return ""
  n = rx_rparse(s, rx_nl1, rx_nh1)
  sorted = 1
  for (i = 2; i <= n; i++) if (rx_nl1[i] < rx_nl1[i - 1]) { sorted = 0; break }
  if (!sorted) rx_rsort(rx_nl1, rx_nh1, n)
  out = ""; cl = rx_nl1[1]; ch = rx_nh1[1]
  for (i = 2; i <= n; i++) {
    if (rx_nl1[i] <= ch + 1) { if (rx_nh1[i] > ch) ch = rx_nh1[i] }
    else { out = out (out == "" ? "" : ",") cl "-" ch; cl = rx_nl1[i]; ch = rx_nh1[i] }
  }
  return out (out == "" ? "" : ",") cl "-" ch
}

function rx_runion(a, b) {
  if (a == "") return b
  if (b == "") return a
  return rx_rnorm(a "," b)
}

# Complement of a normalized set within [0, mx].
function rx_rcompl(s, mx,   n, i, prev, out) {
  n = rx_rparse(s, rx_nl2, rx_nh2)
  prev = 0; out = ""
  for (i = 1; i <= n; i++) {
    if (rx_nl2[i] > prev) out = out (out == "" ? "" : ",") prev "-" (rx_nl2[i] - 1)
    prev = rx_nh2[i] + 1
  }
  if (prev <= mx) out = out (out == "" ? "" : ",") prev "-" mx
  return out
}

# Intersection of normalized sets.
function rx_rinter(a, b,   na, nb, i, j, lo, hi, out) {
  if (a == "" || b == "") return ""
  na = rx_rparse(a, rx_nl3, rx_nh3); nb = rx_rparse(b, rx_nl4, rx_nh4)
  i = 1; j = 1; out = ""
  while (i <= na && j <= nb) {
    lo = rx_nl3[i] > rx_nl4[j] ? rx_nl3[i] : rx_nl4[j]
    hi = rx_nh3[i] < rx_nh4[j] ? rx_nh3[i] : rx_nh4[j]
    if (lo <= hi) out = out (out == "" ? "" : ",") lo "-" hi
    if (rx_nh3[i] < rx_nh4[j]) i++
    else j++
  }
  return out
}

function rx_rsub(a, b, mx) {
  if (a == "" || b == "") return a
  return rx_rinter(a, rx_rcompl(b, mx))
}

# Does the normalized set contain cp?
function rx_rhas(s, cp,   n, i) {
  n = rx_rparse(s, rx_nl5, rx_nh5)
  for (i = 1; i <= n; i++) if (cp >= rx_nl5[i] && cp <= rx_nh5[i]) return 1
  return 0
}

# ---------------------------------------------------------------- string sets (v-mode)
# A set is a concatenation of "<c.c.c>" elements (code points joined by dots); "<>" is the empty string.

function rx_selem(cps) { return "<" cps ">" }

function rx_sunion(a, b,   n, i, e) {
  if (b == "") return a
  if (a == "") return b
  n = split(b, rx_st, ">")
  for (i = 1; i < n; i++) { e = rx_st[i] ">"; if (!index(a, e)) a = a e }
  return a
}

function rx_sinter(a, b,   n, i, e, out) {
  if (a == "" || b == "") return ""
  n = split(a, rx_st2, ">"); out = ""
  for (i = 1; i < n; i++) { e = rx_st2[i] ">"; if (index(b, e)) out = out e }
  return out
}

function rx_ssub(a, b,   n, i, e, out) {
  if (a == "" || b == "") return a
  n = split(a, rx_st3, ">"); out = ""
  for (i = 1; i < n; i++) { e = rx_st3[i] ">"; if (!index(b, e)) out = out e }
  return out
}

# ---------------------------------------------------------------- host-backed data

function rx_host(req,   r) {
  host_error = ""
  r = host_request(req)
  if (host_error != "") { rx_herr = host_error; return "\001" }
  return r
}

# Property ranges, validated strictly by the host; "\001" on failure.
function rx_prop(name, value,   k, r, s) {
  k = name "=" value
  if (k in rx_propc) return rx_propc[k]
  r = rx_host("RXPROP\t" hex(name) "\t" hex(value))
  rx_propc[k] = r
  return r
}

# Closure of a range set under case equivalence (mode 1 unicode folding, mode 0 legacy canonicalize).
function rx_close(set, mode,   k, r, n, i, ascii, a) {
  if (set == "") return ""
  k = mode ":" set
  if (k in rx_clc) return rx_clc[k]
  n = rx_rparse(set, rx_cl1, rx_ch1)
  ascii = (rx_ch1[n] < 128)
  if (ascii) {
    r = set
    a = rx_rinter(set, "65-90")
    if (a != "") r = rx_runion(r, rx_shift(a, 32))
    a = rx_rinter(set, "97-122")
    if (a != "") r = rx_runion(r, rx_shift(a, -32))
    if (mode == 1) {
      if (rx_rhas(set, 75) || rx_rhas(set, 107)) r = rx_runion(r, "8490-8490")
      if (rx_rhas(set, 83) || rx_rhas(set, 115)) r = rx_runion(r, "383-383")
    }
  } else {
    r = rx_host("RXCLOSE\t" mode "\t" set)
    if (r == "\001") { unsupported("Unicode case closure: " rx_herr); return "" }
  }
  rx_clc[k] = r
  return r
}

function rx_shift(s, d,   n, i, out) {
  n = rx_rparse(s, rx_nl6, rx_nh6)
  for (i = 1; i <= n; i++) out = out (i > 1 ? "," : "") (rx_nl6[i] + d) "-" (rx_nh6[i] + d)
  return out
}

# Canonical representative (least member of the closure) of one code point.
function rx_canon(cp, mode,   r, p) {
  if (cp < 128) return (cp >= 97 && cp <= 122) ? cp - 32 : cp
  p = mode ":" cp
  if (p in rx_cnc) return rx_cnc[p]
  r = rx_close(cp "-" cp, mode)
  rx_cnc[p] = substr(r, 1, index(r, "-") - 1) + 0
  return rx_cnc[p]
}

# Fold each code point of a dotted element list to its canonical representative.
function rx_foldelem(cps, mode,   n, i, out) {
  n = split(cps, rx_fe, ".")
  for (i = 1; i <= n; i++) out = out (i > 1 ? "." : "") rx_canon(rx_fe[i] + 0, mode)
  return out
}

# ---------------------------------------------------------------- pattern parser
# Parse state: rx_pat[1..rx_pn] code units (code points under u/v), rx_pi cursor, rx_err message.
# Flags in force: rx_fu (u or v), rx_fv, rx_fi, rx_fm, rx_fs (the last three change in modifier groups).

function rx_bad(msg) {
  if (rx_err == "") rx_err = msg
  return 0
}

function rx_at(i) { return (i >= 1 && i <= rx_pn) ? rx_pat[i] : -1 }
function rx_ch(o) { return rx_at(rx_pi + o) }

function rx_hexv(c) {
  if (c >= 48 && c <= 57) return c - 48
  if (c >= 65 && c <= 70) return c - 55
  if (c >= 97 && c <= 102) return c - 87
  return -1
}

# Value of n hex digits at offset o from the cursor, or -1.
function rx_hexn(o, n,   v, i, d) {
  v = 0
  for (i = 0; i < n; i++) {
    d = rx_hexv(rx_ch(o + i))
    if (d < 0) return -1
    v = v * 16 + d
  }
  return v
}

function rx_cat(acc, item) { return acc == "" ? item : acc "," item }

function rx_squeeze(h,   out, off, rest, rs, rl, p, cnt, endpos, nxt) {
    if (length(h) < 4000000) return h
    out = ""; off = 1
    while (1) {
        rest = substr(h, off)
        if (!match(rest, /005c0075007b(0030)+/)) { out = out rest; break }
        rs = RSTART; rl = RLENGTH; p = rs - 4; cnt = 0
        while (p >= 1 && substr(rest, p, 4) == "005c") { cnt++; p -= 4 }
        if (cnt % 2 == 1) {
            out = out substr(rest, 1, rs + rl - 1)
            off += rs + rl - 1
            continue
        }
        if (rl <= 1012) {
            out = out substr(rest, 1, rs + rl - 1)
            off += rs + rl - 1
            continue
        }
        out = out substr(rest, 1, rs + 11)
        endpos = rs + rl
        nxt = substr(rest, endpos, 4)
        if (nxt == "007d") out = out "0030"
        else if (nxt !~ /^(003[1-9]|004[1-6]|006[1-6])$/) out = out "0030"
        off += endpos - 1
    }
    return out
}
function rx_decode(h, uni,   n, i, u, v, k) {
  n = length(h) / 4; k = 0
  for (i = 1; i <= n; i++) {
    u = rx_unit(substr(h, i * 4 - 3, 4))
    if (uni && u >= 55296 && u <= 56319 && i < n) {
      v = rx_unit(substr(h, i * 4 + 1, 4))
      if (v >= 56320 && v <= 57343) { u = (u - 55296) * 1024 + v - 56320 + 65536; i++ }
    }
    rx_pat[++k] = u
  }
  rx_pn = k; rx_pi = 1
}

# Count capture groups and detect named groups before parsing (needed for \N and \k).
function rx_prescan(   i, c, depth) {
  rx_tot = 0; rx_hasnamed = 0; depth = 0
  for (i = 1; i <= rx_pn; i++) {
    c = rx_pat[i]
    if (c == 92) { i++; continue }
    if (depth > 0) {
      if (c == 93) depth--
      else if (c == 91 && rx_fv) depth++
      continue
    }
    if (c == 91) { depth = 1; continue }
    if (c == 40) {
      if (rx_at(i + 1) != 63) rx_tot++
      else if (rx_at(i + 2) == 60 && rx_at(i + 3) != 61 && rx_at(i + 3) != 33) { rx_tot++; rx_hasnamed = 1 }
    }
  }
}

function rx_node(k, a, b, c,   n) {
  n = ++rx_nn
  rx_nk[n] = k; rx_na[n] = a; rx_nb[n] = b; rx_nc[n] = c
  rx_nf[n] = 0; rx_nl[n] = 0; rx_nx[n] = 0; rx_ns[n] = ""; rx_nd[n] = 0; rx_ne[n] = 0
  return n
}

function rx_add(p, c) {
  if (rx_nl[p]) rx_nx[rx_nl[p]] = c
  else rx_nf[p] = c
  rx_nl[p] = c
}

function rx_char(cp) { return rx_node(2, cp, rx_fi, rx_fu ? 1 : 0) }

# Class node for a (not yet closed) range set; closure over case happens when code is generated.
function rx_setnode(set, inv,   n) {
  n = rx_node(4, 0, inv, rx_fv ? 0 : (rx_fi ? (rx_fu ? 2 : 1) : 0))
  rx_ns[n] = set
  return n
}

# Disjunction with duplicate-named-group scoping across alternatives.
# Sequence parsing is kept in this function so deeply nested groups use only
# three AWK call frames per nesting level.
function rx_p_disj(   alt, n, entry, acc, t, c, cnt, first, seq) {
  entry = rx_names
  while (1) {
    cnt = 0; first = 0; seq = rx_node(5, 0, 0, 0)
    while ((c = rx_ch(0)) != -1 && c != 124 && c != 41) {
      t = rx_p_term()
      if (rx_err != "") return 0
      rx_add(seq, t); cnt++; first = t
    }
    if (cnt == 0) alt = rx_node(1, 0, 0, 0)
    else if (cnt == 1) alt = first
    else alt = seq
    if (!n) {
      if (c != 124) return alt
      n = rx_node(6, 0, 0, 0); rx_add(n, alt)
      acc = substr(rx_names, length(entry) + 1)
    } else {
      rx_add(n, alt)
      acc = acc substr(rx_names, length(entry) + 1)
    }
    if (c != 124) break
    rx_pi++; rx_names = entry
  }
  rx_names = entry acc
  return n
}

# Brace quantifier at the cursor: returns the index of the closing brace (0 if not a quantifier).
function rx_brace(   i, c, lo, hi) {
  i = rx_pi + 1; lo = ""
  while ((c = rx_at(i)) >= 48 && c <= 57) { lo = lo (c - 48); i++ }
  if (lo == "") return 0
  c = rx_at(i)
  if (c == 125) { rx_qmin = lo + 0; rx_qmax = lo + 0; return i }
  if (c != 44) return 0
  i++; hi = ""
  while ((c = rx_at(i)) >= 48 && c <= 57) { hi = hi (c - 48); i++ }
  if (rx_at(i) != 125) return 0
  rx_qmin = lo + 0; rx_qmax = (hi == "") ? -1 : hi + 0
  return i
}

function rx_p_term(   c, g0, atom) {
  g0 = rx_ng
  c = rx_ch(0)
  rx_qok = 1
  if (c == 94) { rx_pi++; atom = rx_node(9, 1, rx_fm, 0); rx_qok = 0 }
  else if (c == 36) { rx_pi++; atom = rx_node(9, 2, rx_fm, 0); rx_qok = 0 }
  else if (c == 40) atom = rx_p_group()
  else if (c == 46) { rx_pi++; atom = rx_node(3, rx_fs, 0, 0) }
  else if (c == 91) atom = rx_fv ? rx_p_classv() : rx_p_class()
  else if (c == 92) atom = rx_p_escape()
  else if (c == 42 || c == 43 || c == 63) return rx_bad("Nothing to repeat")
  else if (c == 123) {
    if (rx_fu) return rx_bad("Nothing to repeat")
    if (rx_brace()) return rx_bad("Nothing to repeat")
    rx_pi++; atom = rx_char(123)
  }
  else if ((c == 125 || c == 93) && rx_fu) return rx_bad("Lone quantifier brackets")
  else { rx_pi++; atom = rx_char(c) }
  if (rx_err != "" || !atom) return 0
  return rx_p_quant(atom, g0)
}

# Optional quantifier after an atom; wraps it in a quantifier node.
function rx_p_quant(atom, g0,   c, e, min, max, lazy, q) {
  c = rx_ch(0)
  if (c == 42) { min = 0; max = -1; rx_pi++ }
  else if (c == 43) { min = 1; max = -1; rx_pi++ }
  else if (c == 63) { min = 0; max = 1; rx_pi++ }
  else if (c == 123) {
    e = rx_brace()
    if (!e) {
      if (rx_fu) return rx_bad("Incomplete quantifier")
      return atom
    }
    min = rx_qmin; max = rx_qmax; rx_pi = e + 1
  }
  else return atom
  if (!rx_qok) return rx_bad("Nothing to repeat")
  if (max >= 0 && min > max) return rx_bad("numbers out of order in {} quantifier")
  lazy = 0
  if (rx_ch(0) == 63) { lazy = 1; rx_pi++ }
  q = rx_node(11, min, max, lazy ? 0 : 1)
  rx_add(q, atom)
  rx_nd[q] = g0 + 1; rx_ne[q] = rx_ng
  return q
}

function rx_endgroup() {
  if (rx_ch(0) != 41) return rx_bad("Unterminated group")
  rx_pi++
  return 1
}

# At "(": capture, non-capture, named, lookaround and modifier groups.
function rx_p_group(   c2, c3, idx, name, body, n, s_pi, s_ng, s_nn, s_qok, base, cnt, k, typ) {
  # A chain of simple capturing/non-capturing groups is parsed with an
  # explicit stack.  This avoids one AWK call frame per nested group and lets
  # deeply parenthesized patterns run on mawk's bounded eval stack.
  s_pi = rx_pi; s_ng = rx_ng; s_nn = rx_nn; s_qok = rx_qok
  base = rx_pgsp; cnt = 0
  while (rx_ch(0) == 40) {
    if (rx_ch(1) != 63) {
      rx_pi++
      idx = ++rx_ng; rx_gname[idx] = ""
      rx_pgsp++; rx_pgkT[rx_pgsp] = 1; rx_pgkI[rx_pgsp] = idx
    } else if (rx_ch(2) == 58) {
      rx_pi += 3
      rx_pgsp++; rx_pgkT[rx_pgsp] = 0; rx_pgkI[rx_pgsp] = 0
    } else break
    cnt++
  }
  if (cnt > 0) {
    rx_pgsN[base] = rx_names; rx_pgsA[base] = rx_alln; rx_pgsK[base] = rx_knames
    body = rx_p_disj()
    if (rx_err != "") { rx_pgsp = base; return 0 }
    k = base + cnt
    while (k > base) {
      if (rx_ch(0) != 41) break
      rx_pi++; rx_qok = 1
      typ = rx_pgkT[k]
      if (typ == 1) {
        n = rx_node(7, rx_pgkI[k], 0, 0); rx_add(n, body); body = n
      }
      k--
    }
    rx_pgsp = base
    if (k == base) return body
    # The outer group had content after its nested group: reparse with the
    # ordinary recursive path after restoring the parser snapshot.
    rx_pi = s_pi; rx_ng = s_ng; rx_nn = s_nn; rx_qok = s_qok
    rx_names = rx_pgsN[base]; rx_alln = rx_pgsA[base]; rx_knames = rx_pgsK[base]
  }
  rx_pi++
  if (rx_ch(0) != 63) {
    idx = ++rx_ng; rx_gname[idx] = ""
    body = rx_p_disj()
    if (rx_err != "" || !rx_endgroup()) return 0
    n = rx_node(7, idx, 0, 0); rx_add(n, body); rx_qok = 1
    return n
  }
  c2 = rx_ch(1); c3 = rx_ch(2)
  if (c2 == 58) {
    rx_pi += 2
    body = rx_p_disj()
    if (rx_err != "" || !rx_endgroup()) return 0
    rx_qok = 1
    return body
  }
  if (c2 == 61 || c2 == 33) { rx_pi += 2; return rx_p_look(1, c2 == 33) }
  if (c2 == 60 && (c3 == 61 || c3 == 33)) { rx_pi += 3; return rx_p_look(2, c3 == 33) }
  if (c2 == 60) {
    rx_pi += 2
    name = rx_p_gname()
    if (rx_err != "") return 0
    if (index(rx_names "|", "|" name "|")) return rx_bad("Duplicate capture group name")
    rx_names = rx_names "|" name
    if (!index(rx_alln "|", "|" name "|")) rx_alln = rx_alln "|" name
    idx = ++rx_ng; rx_gname[idx] = name
    body = rx_p_disj()
    if (rx_err != "" || !rx_endgroup()) return 0
    n = rx_node(7, idx, 0, 0); rx_add(n, body); rx_qok = 1
    return n
  }
  rx_pi++
  return rx_p_modifiers()
}

function rx_p_capture(idx,   body, n) {
  body = rx_p_disj()
  if (rx_err != "" || !rx_endgroup()) return 0
  n = rx_node(7, idx, 0, 0); rx_add(n, body)
  rx_qok = 1
  return n
}

function rx_p_plain(   body) {
  body = rx_p_disj()
  if (rx_err != "" || !rx_endgroup()) return 0
  rx_qok = 1
  return body
}

function rx_p_look(kind, neg,   body, n) {
  body = rx_p_disj()
  if (rx_err != "" || !rx_endgroup()) return 0
  n = rx_node(10, kind, neg, 0); rx_add(n, body)
  rx_qok = (kind == 1 && !rx_fu)
  return n
}

# (?ims-ims: ... ) with the cursor after the "?".
function rx_p_modifiers(   add, rem, ch, si, sm, ss, body) {
  add = ""; rem = ""
  while ((ch = rx_ch(0)) == 105 || ch == 109 || ch == 115) {
    if (index(add, sprintf("%c", ch))) return rx_bad("Repeated flag in group modifiers")
    add = add sprintf("%c", ch); rx_pi++
  }
  if (rx_ch(0) == 45) {
    rx_pi++
    while ((ch = rx_ch(0)) == 105 || ch == 109 || ch == 115) {
      if (index(rem, sprintf("%c", ch)) || index(add, sprintf("%c", ch))) return rx_bad("Repeated flag in group modifiers")
      rem = rem sprintf("%c", ch); rx_pi++
    }
    if (rem == "" && add == "") return rx_bad("Invalid group")
  }
  if (rx_ch(0) != 58) return rx_bad("Invalid group")
  rx_pi++
  si = rx_fi; sm = rx_fm; ss = rx_fs
  if (index(add, "i")) rx_fi = 1
  if (index(add, "m")) rx_fm = 1
  if (index(add, "s")) rx_fs = 1
  if (index(rem, "i")) rx_fi = 0
  if (index(rem, "m")) rx_fm = 0
  if (index(rem, "s")) rx_fs = 0
  body = rx_p_plain()
  rx_fi = si; rx_fm = sm; rx_fs = ss
  return body
}

# ---------------------------------------------------------------- group names

function rx_isidstart(cp) {
  if (cp < 128) return (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) || cp == 36 || cp == 95
  if (cp >= 55296 && cp <= 57343) return 0
  if (rx_ids == "") rx_ids = rx_prop("ID_Start", "")
  return rx_rhas(rx_ids, cp)
}

function rx_isidcont(cp) {
  if (cp < 128) return (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122) || (cp >= 48 && cp <= 57) || cp == 36 || cp == 95
  if (cp == 8204 || cp == 8205) return 1
  if (cp >= 55296 && cp <= 57343) return 0
  if (rx_idc == "") rx_idc = rx_prop("ID_Continue", "")
  return rx_rhas(rx_idc, cp)
}

# One identifier code point in a group name (literal, \uXXXX, \u{X...}); -1 on error.
function rx_p_idchar(   c, v, w, i, d) {
  c = rx_ch(0)
  if (c != 92) {
    rx_pi++
    if (c >= 55296 && c <= 56319 && !rx_fu) {
      w = rx_ch(0)
      if (w >= 56320 && w <= 57343) { rx_pi++; return (c - 55296) * 1024 + w - 56320 + 65536 }
    }
    return c
  }
  if (rx_ch(1) != 117) { rx_bad("Invalid capture group name"); return -1 }
  if (rx_ch(2) == 123) {
    v = 0; i = 3
    while ((d = rx_hexv(rx_ch(i))) >= 0) { v = v * 16 + d; i++; if (v > 1114111) { rx_bad("Invalid Unicode escape"); return -1 } }
    if (i == 3 || rx_ch(i) != 125) { rx_bad("Invalid Unicode escape"); return -1 }
    rx_pi += i + 1
    return v
  }
  v = rx_hexn(2, 4)
  if (v < 0) { rx_bad("Invalid Unicode escape"); return -1 }
  rx_pi += 6
  if (v >= 55296 && v <= 56319 && rx_ch(0) == 92 && rx_ch(1) == 117) {
    w = rx_hexn(2, 4)
    if (w >= 56320 && w <= 57343) { rx_pi += 6; return (v - 55296) * 1024 + w - 56320 + 65536 }
  }
  return v
}

# Group name up to and including ">"; returns the name as raw UTF-8 bytes.
function rx_p_gname(   name, c, cp, first) {
  name = ""; first = 1
  while (1) {
    c = rx_ch(0)
    if (c == -1) { rx_bad("Invalid capture group name"); return "" }
    if (c == 62) { rx_pi++; break }
    cp = rx_p_idchar()
    if (cp < 0) return ""
    if (first ? !rx_isidstart(cp) : !rx_isidcont(cp)) { rx_bad("Invalid capture group name"); return "" }
    name = name utf8(rx_cphex(cp))
    first = 0
  }
  if (name == "") rx_bad("Invalid capture group name")
  return name
}

# ---------------------------------------------------------------- escapes

# Up to three octal digits (Annex B); the cursor is on the first digit.
function rx_octal(   v, d) {
  v = rx_ch(0) - 48; rx_pi++
  d = rx_ch(0)
  if (d >= 48 && d <= 55) {
    v = v * 8 + d - 48; rx_pi++
    d = rx_ch(0)
    if (v < 32 && d >= 48 && d <= 55) { v = v * 8 + d - 48; rx_pi++ }
  }
  return v
}

# \u escape; the cursor is on "u".
function rx_p_uescape(   v, w, i, d) {
  if (rx_fu) {
    if (rx_ch(1) == 123) {
      v = 0; i = 2
      while ((d = rx_hexv(rx_ch(i))) >= 0) { v = v * 16 + d; i++; if (v > 1114111) { rx_bad("Invalid Unicode escape"); return -1 } }
      if (i == 2 || rx_ch(i) != 125) { rx_bad("Invalid Unicode escape"); return -1 }
      rx_pi += i + 1
      return v
    }
    v = rx_hexn(1, 4)
    if (v < 0) { rx_bad("Invalid Unicode escape"); return -1 }
    rx_pi += 5
    if (v >= 55296 && v <= 56319 && rx_ch(0) == 92 && rx_ch(1) == 117) {
      w = rx_hexn(2, 4)
      if (w >= 56320 && w <= 57343) { rx_pi += 6; return (v - 55296) * 1024 + w - 56320 + 65536 }
    }
    return v
  }
  v = rx_hexn(1, 4)
  if (v >= 0) { rx_pi += 5; return v }
  rx_pi++
  return 117
}

# CharacterEscape after the backslash (cursor on the escape letter); returns a code point or -1.
function rx_p_cescape(incls,   c, d, v) {
  c = rx_ch(0)
  if (c == 102) { rx_pi++; return 12 }
  if (c == 110) { rx_pi++; return 10 }
  if (c == 114) { rx_pi++; return 13 }
  if (c == 116) { rx_pi++; return 9 }
  if (c == 118) { rx_pi++; return 11 }
  if (c == 99) {
    d = rx_ch(1)
    if ((d >= 65 && d <= 90) || (d >= 97 && d <= 122)) { rx_pi += 2; return d % 32 }
    if (incls && !rx_fu && ((d >= 48 && d <= 57) || d == 95)) { rx_pi += 2; return d % 32 }
    if (rx_fu) { rx_bad("Invalid unicode escape"); return -1 }
    return 92
  }
  if (c == 120) {
    v = rx_hexn(1, 2)
    if (v >= 0) { rx_pi += 3; return v }
    if (rx_fu) { rx_bad("Invalid escape"); return -1 }
    rx_pi++
    return 120
  }
  if (c == 117) return rx_p_uescape()
  if (rx_fu) {
    if ((c > 0 && c < 128 && index("^$\\.*+?()[]{}|/", sprintf("%c", c))) || (incls && c == 45)) { rx_pi++; return c }
    rx_bad("Invalid escape")
    return -1
  }
  if (c == 107 && rx_hasnamed) { rx_bad("Invalid named reference"); return -1 }
  rx_pi++
  return c
}

# Base range set of \d \s \w (lower-case letter code); the negated forms complement it.
function rx_escbase(c) {
  if (c == 100) return rx_DIGIT
  if (c == 115) return rx_SPACE
  if (rx_fu && rx_fi) return rx_runion(rx_WORD, "383-383,8490-8490")
  return rx_WORD
}

# Set for a leaf (\d, \p, ...): v-mode with i closes the base before complementing.
function rx_leaf(base, neg) {
  if (rx_fv && rx_fi) base = rx_close(base, 1)
  if (neg) return rx_rcompl(base, rx_fu ? 1114111 : 65535)
  return base
}

function rx_esc(c) {
  return rx_leaf(rx_escbase(c < 97 ? c + 32 : c), c < 97)
}

function rx_isesc(c) { return c == 100 || c == 68 || c == 115 || c == 83 || c == 119 || c == 87 }

# \p{...}: cursor after the p/P; sets rx_pname/rx_pval/rx_phas.
function rx_p_propname(   c, name, val) {
  if (rx_ch(0) != 123) return rx_bad("Invalid property name")
  rx_pi++
  name = ""; val = ""; rx_phas = 0
  while ((c = rx_ch(0)) != -1 && ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95)) { name = name sprintf("%c", c); rx_pi++ }
  if (rx_ch(0) == 61) {
    rx_pi++; rx_phas = 1
    while ((c = rx_ch(0)) != -1 && ((c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95)) { val = val sprintf("%c", c); rx_pi++ }
    if (val == "") return rx_bad("Invalid property name")
  }
  if (rx_ch(0) != 125 || name == "") return rx_bad("Invalid property name")
  rx_pi++
  rx_pname = name; rx_pval = val
  return 1
}

# Ranges for the property parsed by rx_p_propname; "" with rx_err set on failure.
function rx_propset(   nm, r, c) {
  nm = rx_pname
  if (rx_phas) {
    if (!(nm == "General_Category" || nm == "gc" || nm == "Script" || nm == "sc" || nm == "Script_Extensions" || nm == "scx")) { rx_bad("Invalid property name"); return "" }
    r = rx_prop(nm, rx_pval)
  } else if (nm in rx_bin) {
    c = rx_bin[nm]
    if (c == "ASCII") return "0-127"
    if (c == "Any") return rx_ALL
    if (c == "Assigned") {
      r = rx_prop("General_Category", "Cn")
      return r == "\001" ? (rx_bad("Invalid property name") "") : rx_rcompl(r, 1114111)
    }
    r = rx_prop(c, "")
  } else r = rx_prop("General_Category", nm)
  if (r == "\001") { rx_bad("Invalid property name"); return "" }
  return r
}

# Atom-level escape (cursor on the backslash).
function rx_p_escape(   c, d, n, i, cp, name, set, neg) {
  rx_pi++
  c = rx_ch(0)
  if (c == -1) return rx_bad("\\ at end of pattern")
  if (c == 98) { rx_pi++; rx_qok = 0; return rx_node(9, 3, rx_fu && rx_fi, 0) }
  if (c == 66) { rx_pi++; rx_qok = 0; return rx_node(9, 4, rx_fu && rx_fi, 0) }
  if (rx_fu && (c == 65 || c == 122 || c == 90)) { rx_pi++; rx_qok = 0; return rx_node(9, c == 65 ? 5 : (c == 122 ? 6 : 7), 0, 0) }
  if (c >= 49 && c <= 57) {
    n = 0; i = rx_pi
    while ((d = rx_at(i)) >= 48 && d <= 57) { n = n * 10 + d - 48; i++ }
    if (n <= rx_tot) { rx_pi = i; return rx_node(8, n, rx_fi, rx_fu ? 1 : 0) }
    if (rx_fu) return rx_bad("Invalid escape")
    if (c >= 56) { rx_pi++; return rx_char(c) }
    return rx_char(rx_octal())
  }
  if (c == 48) {
    d = rx_ch(1)
    if (d >= 48 && d <= 57) {
      if (rx_fu) return rx_bad("Invalid decimal escape")
      return rx_char(rx_octal())
    }
    rx_pi++
    return rx_char(0)
  }
  if (rx_isesc(c)) { rx_pi++; return rx_setnode(rx_esc(c), 0) }
  if ((c == 112 || c == 80) && rx_fu) {
    neg = (c == 80)
    rx_pi++
    if (!rx_p_propname()) return 0
    if (rx_fv && !rx_phas && (rx_pname in rx_strprop)) {
      if (neg) return rx_bad("Invalid property name")
      return rx_p_strprop()
    }
    set = rx_propset()
    if (rx_err != "") return 0
    return rx_setnode(rx_leaf(set, neg), 0)
  }
  if (c == 107 && (rx_fu || rx_hasnamed)) {
    rx_pi++
    if (rx_ch(0) != 60) return rx_bad("Invalid named reference")
    rx_pi++
    name = rx_p_gname()
    if (rx_err != "") return 0
    if (!index(rx_knames "|", "|" name "|")) rx_knames = rx_knames "|" name
    n = rx_node(8, 0, rx_fi, rx_fu ? 1 : 0)
    rx_ns[n] = name
    return n
  }
  cp = rx_p_cescape(0)
  if (cp < 0) return 0
  return rx_char(cp)
}

# ---------------------------------------------------------------- character classes (u and legacy)

# One class atom: returns a code point, or -2 when it is a set left in rx_cset; -1 on error.
function rx_p_clsatom(   c, d, set, neg) {
  c = rx_ch(0)
  if (c == -1) { rx_bad("Unterminated character class"); return -1 }
  if (c != 92) { rx_pi++; return c }
  rx_pi++
  c = rx_ch(0)
  if (c == -1) { rx_bad("\\ at end of pattern"); return -1 }
  if (rx_isesc(c)) { rx_pi++; rx_cset = rx_esc(c); return -2 }
  if ((c == 112 || c == 80) && rx_fu) {
    neg = (c == 80)
    rx_pi++
    if (!rx_p_propname()) return -1
    set = rx_propset()
    if (rx_err != "") return -1
    rx_cset = rx_leaf(set, neg)
    return -2
  }
  if (c == 98) { rx_pi++; return 8 }
  if (c == 45 && rx_fu) { rx_pi++; return 45 }
  if (c >= 48 && c <= 57) {
    if (rx_fu) {
      d = rx_ch(1)
      if (c == 48 && !(d >= 48 && d <= 57)) { rx_pi++; return 0 }
      rx_bad("Invalid class escape")
      return -1
    }
    if (c >= 56) { rx_pi++; return c }
    return rx_octal()
  }
  return rx_p_cescape(1)
}

function rx_p_class(   inv, acc, a, b, c, aset, n) {
  rx_pi++
  inv = 0
  if (rx_ch(0) == 94) { inv = 1; rx_pi++ }
  acc = ""
  while (1) {
    c = rx_ch(0)
    if (c == -1) return rx_bad("Unterminated character class")
    if (c == 93) { rx_pi++; break }
    a = rx_p_clsatom()
    if (rx_err != "") return 0
    aset = rx_cset
    if (rx_ch(0) == 45 && rx_at(rx_pi + 1) != 93 && rx_at(rx_pi + 1) != -1) {
      rx_pi++
      b = rx_p_clsatom()
      if (rx_err != "") return 0
      if (a >= 0 && b >= 0) {
        if (a > b) return rx_bad("Range out of order in character class")
        acc = rx_cat(acc, a "-" b)
        continue
      }
      if (rx_fu) return rx_bad("Invalid character class")
      acc = rx_cat(acc, a >= 0 ? a "-" a : aset)
      acc = rx_cat(acc, "45-45")
      acc = rx_cat(acc, b >= 0 ? b "-" b : rx_cset)
      continue
    }
    acc = rx_cat(acc, a >= 0 ? a "-" a : aset)
  }
  n = rx_setnode(rx_rnorm(acc), inv)
  return n
}

# ---------------------------------------------------------------- v-mode class sets
# Operand results travel in rx_or (ranges), rx_os (string set), rx_om (may contain strings).

# Dotted code point list of a hex UTF-16 string; count in rx_hcn.
function rx_hexcps(h,   n, i, u, v, out) {
  n = length(h) / 4; rx_hcn = 0; out = ""
  for (i = 1; i <= n; i++) {
    u = rx_unit(substr(h, i * 4 - 3, 4))
    if (u >= 55296 && u <= 56319 && i < n) {
      v = rx_unit(substr(h, i * 4 + 1, 4))
      if (v >= 56320 && v <= 57343) { u = (u - 55296) * 1024 + v - 56320 + 65536; i++ }
    }
    out = out (rx_hcn ? "." : "") u; rx_hcn++
  }
  return out
}

function rx_foldset(s, mode,   n, i, out) {
  if (s == "") return ""
  n = split(s, rx_fs1, ">")
  for (i = 1; i < n; i++) out = out "<" rx_foldelem(substr(rx_fs1[i], 2), mode) ">"
  return out
}

# Property of strings (v-mode \p{RGI_Emoji} ...): elements of one code point become ranges.
function rx_strpropset(name,   list, n, i, cps, r, s) {
  if (!(name in rx_strr)) {
    list = rx_host("RXSTR\t" hex(name))
    if (list == "\001") { rx_bad("Invalid property name"); return }
    n = split(list, rx_sl, ",")
    r = ""; s = ""
    for (i = 1; i <= n; i++) {
      if (rx_sl[i] == "") continue
      cps = rx_hexcps(rx_sl[i])
      if (rx_hcn == 1) r = rx_cat(r, cps "-" cps)
      else s = s "<" cps ">"
    }
    rx_strr[name] = rx_rnorm(r); rx_strs[name] = s
  }
  r = rx_strr[name]; s = rx_strs[name]
  if (rx_fi) { r = rx_close(r, 1); s = rx_foldset(s, 1) }
  rx_or = r; rx_os = s; rx_om = 1
}

function rx_p_strprop() {
  rx_strpropset(rx_pname)
  if (rx_err != "") return 0
  return rx_vnode(rx_or, rx_os)
}

# Node for a v-mode set: strings (longest first), then the single characters, then the empty string.
function rx_vnode(r, s,   alt, cnt, i, maxl, hasempty, e, L, seq, j) {
  if (s == "") return rx_setnode(r, 0)
  alt = rx_node(6, 0, 0, 0)
  cnt = split(s, rx_vt, ">")
  maxl = 0; hasempty = 0
  for (i = 1; i < cnt; i++) {
    e = substr(rx_vt[i], 2)
    if (e == "") { hasempty = 1; rx_vl[i] = 0 }
    else rx_vl[i] = split(e, rx_vp, ".")
    if (rx_vl[i] > maxl) maxl = rx_vl[i]
  }
  for (L = maxl; L >= 2; L--)
    for (i = 1; i < cnt; i++)
      if (rx_vl[i] == L) {
        split(substr(rx_vt[i], 2), rx_vp, ".")
        seq = rx_node(5, 0, 0, 0)
        for (j = 1; j <= L; j++) rx_add(seq, rx_char(rx_vp[j] + 0))
        rx_add(alt, seq)
      }
  if (r != "") rx_add(alt, rx_setnode(r, 0))
  if (hasempty) rx_add(alt, rx_node(1, 0, 0, 0))
  return alt
}

# ClassSetCharacter; returns the code point or -1.
function rx_cvchar(   c, d) {
  c = rx_ch(0)
  if (c == -1) { rx_bad("Unterminated character class"); return -1 }
  if (c == 92) {
    d = rx_ch(1)
    if (d == 98) { rx_pi += 2; return 8 }
    if (d > 0 && d < 128 && index("&-!#%,:;<=>@`~", sprintf("%c", d))) { rx_pi += 2; return d }
    rx_pi++
    if (d >= 48 && d <= 57) {
      if (d == 48 && !(rx_ch(1) >= 48 && rx_ch(1) <= 57)) { rx_pi++; return 0 }
      rx_bad("Invalid class escape")
      return -1
    }
    return rx_p_cescape(1)
  }
  if (c > 0 && c < 128 && index("()[]{}/-|", sprintf("%c", c))) { rx_bad("Invalid character in character class"); return -1 }
  if (c > 0 && c < 128 && index("&!#$%*+,.:;<=>?@^`~", sprintf("%c", c)) && rx_ch(1) == c) { rx_bad("Invalid set operation in character class"); return -1 }
  rx_pi++
  return c
}

# \q{abc|d|} at the cursor (on the backslash).
function rx_p_cvq(   c, cp, cur, ncp, r, s, m) {
  rx_pi += 2
  if (rx_ch(0) != 123) return rx_bad("Invalid escape")
  rx_pi++
  r = ""; s = ""; m = 0; cur = ""; ncp = 0
  while (1) {
    c = rx_ch(0)
    if (c == -1) return rx_bad("Invalid escape")
    if (c == 125 || c == 124) {
      if (ncp == 1) r = rx_cat(r, cur "-" cur)
      else { s = s "<" cur ">"; m = 1 }
      cur = ""; ncp = 0
      rx_pi++
      if (c == 125) break
      continue
    }
    cp = rx_cvchar()
    if (rx_err != "") return 0
    cur = cur (ncp ? "." : "") cp; ncp++
  }
  r = rx_rnorm(r)
  if (rx_fi) { r = rx_close(r, 1); s = rx_foldset(s, 1) }
  rx_or = r; rx_os = s; rx_om = m
  return 1
}

function rx_p_cvopd(   c, d, a, b, neg, set, r) {
  c = rx_ch(0)
  rx_om = 0; rx_os = ""; rx_or = ""; rx_oisr = 0
  if (c == 91) {
    if (!rx_p_cv()) return 0
    rx_or = rx_vr; rx_os = rx_vs; rx_om = rx_vm; rx_oisr = 0
    return 1
  }
  if (c == 92) {
    d = rx_ch(1)
    if (d == 113) return rx_p_cvq()
    if (rx_isesc(d)) { rx_pi += 2; rx_or = rx_esc(d); return 1 }
    if (d == 112 || d == 80) {
      neg = (d == 80); rx_pi += 2
      if (!rx_p_propname()) return 0
      if (!rx_phas && (rx_pname in rx_strprop)) {
        if (neg) return rx_bad("Invalid property name")
        rx_strpropset(rx_pname)
        return rx_err == "" ? 1 : 0
      }
      set = rx_propset()
      if (rx_err != "") return 0
      rx_or = rx_leaf(set, neg)
      return 1
    }
  }
  a = rx_cvchar()
  if (rx_err != "") return 0
  if (rx_ch(0) == 45 && rx_ch(1) != 45) {
    rx_pi++
    b = rx_cvchar()
    if (rx_err != "") return 0
    if (a > b) return rx_bad("Range out of order in character class")
    r = a "-" b; rx_oisr = 1
  } else r = a "-" a
  rx_or = rx_fi ? rx_close(r, 1) : r
  return 1
}

# ClassContents with set operations; results in rx_vr/rx_vs/rx_vm.
function rx_p_cv(   inv, r, s, m, c) {
  rx_pi++
  inv = 0
  if (rx_ch(0) == 94) { inv = 1; rx_pi++ }
  r = ""; s = ""; m = 0
  c = rx_ch(0)
  if (c != 93) {
    if (c == -1) return rx_bad("Unterminated character class")
    if (!rx_p_cvopd()) return 0
    r = rx_or; s = rx_os; m = rx_om
    c = rx_ch(0)
    if (rx_oisr && ((c == 38 && rx_ch(1) == 38) || (c == 45 && rx_ch(1) == 45))) return rx_bad("Invalid set operation in character class")
    if (c == 38 && rx_ch(1) == 38) {
      while (rx_ch(0) == 38 && rx_ch(1) == 38) {
        rx_pi += 2
        if (rx_ch(0) == 38) return rx_bad("Invalid set operation in character class")
        if (!rx_p_cvopd() || rx_oisr) return rx_bad("Invalid set operation in character class")
        r = rx_rinter(r, rx_or); s = rx_sinter(s, rx_os); m = m && rx_om
      }
    } else if (c == 45 && rx_ch(1) == 45) {
      while (rx_ch(0) == 45 && rx_ch(1) == 45) {
        rx_pi += 2
        if (!rx_p_cvopd() || rx_oisr) return rx_bad("Invalid set operation in character class")
        r = rx_rsub(r, rx_or, 1114111); s = rx_ssub(s, rx_os)
      }
    } else {
      while ((c = rx_ch(0)) != 93) {
        if (c == -1) return rx_bad("Unterminated character class")
        if ((c == 38 && rx_ch(1) == 38) || (c == 45 && rx_ch(1) == 45)) return rx_bad("Invalid set operation in character class")
        if (!rx_p_cvopd()) return 0
        r = rx_runion(r, rx_or); s = rx_sunion(s, rx_os); m = m || rx_om
      }
    }
  }
  if (rx_ch(0) != 93) return rx_bad("Invalid set operation in character class")
  rx_pi++
  if (inv) {
    if (m) return rx_bad("Negated character class may contain strings")
    r = rx_rcompl(r, 1114111)
  }
  rx_vr = r; rx_vs = s; rx_vm = inv ? 0 : m
  return 1
}

function rx_p_classv() {
  if (!rx_p_cv()) return 0
  return rx_vnode(rx_vr, rx_vs)
}

# ---------------------------------------------------------------- flags and compilation

# Validate a flags string (raw ASCII/UTF-8); returns "" or an error message.
function rx_pflags(f,   i, c, n, seen) {
  n = length(f)
  for (i = 1; i <= n; i++) {
    c = substr(f, i, 1)
    if (!index("dgimsuvy", c) || c == "") return "Invalid regular expression flags"
    if (index(seen, c)) return "Invalid regular expression flags"
    seen = seen c
  }
  if (index(seen, "u") && index(seen, "v")) return "Invalid regular expression flags"
  return ""
}

# Compile (and cache) pattern string id + flags; returns the program id or 0 with rx_err set.
function rx_compile(sid, flags,   key, root, prog, i, n, nm, e) {
  key = sid "," flags
  if (key in rx_pcache) return rx_pcache[key]
  rx_err = ""
  e = rx_pflags(flags)
  if (e != "") { rx_err = e; return 0 }
  rx_fv = index(flags, "v") > 0; rx_fu = (rx_fv || index(flags, "u") > 0) ? 1 : 0
  rx_fi = index(flags, "i") > 0; rx_fm = index(flags, "m") > 0; rx_fs = index(flags, "s") > 0
  h = rx_h(sid)
  if (rx_fu) h = rx_squeeze(h)
  rx_decode(h, rx_fu)
  rx_prescan()
  rx_nn = 0; rx_ng = 0; rx_names = ""; rx_alln = ""; rx_knames = ""
  root = rx_p_disj()
  if (rx_err == "" && rx_pi <= rx_pn) rx_bad(rx_ch(0) == 41 ? "Unmatched ')'" : "Unexpected character")
  if (rx_err == "" && rx_knames != "") {
    n = split(rx_knames, rx_kn, "|")
    for (i = 2; i <= n; i++) if (!index(rx_alln "|", "|" rx_kn[i] "|")) rx_bad("Invalid named capture referenced")
  }
  if (rx_err != "") return 0
  prog = ++rx_nprog
  rx_Pstart[prog] = rx_pcn + 1; rx_nreg = 0
  rx_gen(root, 0)
  rx_emit(rx_MATCH, 0, 0, 0, 0)
  rx_Pncap[prog] = rx_ng; rx_Pnreg[prog] = rx_nreg; rx_Puni[prog] = rx_fu
  rx_Pfirst[prog] = rx_first(root)
  rx_Pnamed[prog] = (rx_alln != "")
  for (i = 1; i <= rx_ng; i++) rx_Pgn[prog, i] = rx_gname[i]
  rx_pcache[key] = prog
  return prog
}

# ---------------------------------------------------------------- code generation

function rx_emit(op, a, b, c, d) {
  ++rx_pcn
  rx_op[rx_pcn] = op; rx_a[rx_pcn] = a; rx_b[rx_pcn] = b; rx_c[rx_pcn] = c; rx_d[rx_pcn] = d
  return rx_pcn
}

# Store a class (normalized ranges) in the flat range table; returns its id.
function rx_newclass(set,   id, n, i) {
  id = ++rx_ncls
  n = rx_rparse(set, rx_gl, rx_gh)
  rx_ccb[id] = rx_clN; rx_ccn[id] = n
  for (i = 1; i <= n; i++) { rx_cclo[rx_clN + i] = rx_gl[i]; rx_cchi[rx_clN + i] = rx_gh[i] }
  rx_clN += n
  return id
}

# Smallest possible match length (0 when the node may match empty).
function rx_minlen(n,   k, c, t, m) {
  k = rx_nk[n]
  if (k == 2 || k == 3 || k == 4) return 1
  if (k == 5) {
    t = 0
    for (c = rx_nf[n]; c; c = rx_nx[c]) t += rx_minlen(c)
    return t
  }
  if (k == 6) {
    m = -1
    for (c = rx_nf[n]; c; c = rx_nx[c]) { t = rx_minlen(c); if (m < 0 || t < m) m = t }
    return m < 0 ? 0 : m
  }
  if (k == 7) return rx_minlen(rx_nf[n])
  if (k == 11) return rx_na[n] > 0 ? rx_minlen(rx_nf[n]) : 0
  return 0
}

# First code unit every match must start with, or -1.
function rx_first(n,   k, c) {
  while (n) {
    k = rx_nk[n]
    if (k == 2) {
      if (rx_nb[n]) return -1
      c = rx_na[n]
      return c >= 65536 ? 55296 + int((c - 65536) / 1024) : c
    }
    if (k == 5) { n = rx_nf[n]; continue }
    if (k == 7) { n = rx_nf[n]; continue }
    if (k == 11) {
      if (rx_na[n] >= 1) { n = rx_nf[n]; continue }
      return -1
    }
    return -1
  }
  return -1
}

function rx_genrev(c, dir) {
  if (!c) return
  rx_genrev(rx_nx[c], dir)
  rx_gen(c, dir)
}

function rx_gen(n, dir,   k) {
  k = rx_nk[n]
  if (k == 1) return
  if (k == 5) rx_gen_seq(n, dir)
  else if (k == 6) rx_gen_alt(n, dir)
  else if (k == 7) rx_gen_group(n, dir)
  else if (k == 10) rx_gen_look(n)
  else if (k == 11) rx_gen_quant(n, dir)
  else rx_gen_leaf(n, dir)
}

function rx_gen_leaf(n, dir,   k, c, cs, j, p, i, g, list, cnt) {
  k = rx_nk[n]
  if (k == 2) {
    c = rx_na[n]
    if (rx_nb[n]) {
      cs = rx_close(c "-" c, rx_nc[n])
      if (cs != c "-" c) { rx_emit(rx_CLASS, rx_newclass(cs), 0, 0, dir); return }
    }
    rx_emit(rx_CHAR, c, 0, 0, dir)
  } else if (k == 3) rx_emit(rx_ANY, rx_na[n], 0, 0, dir)
  else if (k == 4) {
    cs = rx_ns[n]
    if (rx_nc[n] > 0) cs = rx_close(cs, rx_nc[n] - 1)
    rx_emit(rx_CLASS, rx_newclass(cs), rx_nb[n], 0, dir)
  } else if (k == 8) {
    g = rx_na[n]; list = ""; cnt = 0
    if (g > 0) { list = "|" g; cnt = 1 }
    else for (i = 1; i <= rx_ng; i++) if (rx_gname[i] == rx_ns[n]) { list = list "|" i; cnt++ }
    p = rx_emit(rx_BREF, rx_nc[n], rx_nb[n], cnt == 1 ? substr(list, 2) + 0 : 0, dir)
    rx_bl[p] = list
  } else {
    j = rx_na[n]
    rx_emit(j == 1 ? rx_BOL : (j == 2 ? rx_EOL : (j == 3 ? rx_WORDB : (j == 4 ? rx_NWORDB : (j == 5 ? rx_BEGIN : (j == 6 ? rx_END : rx_ENDNL))))), rx_nb[n], 0, 0, 0)
  }
}

function rx_gen_seq(n, dir,   c) {
  if (dir) rx_genrev(rx_nf[n], dir)
  else for (c = rx_nf[n]; c; c = rx_nx[c]) rx_gen(c, dir)
}

function rx_gen_alt(n, dir,   c, p, jl, nj, i) {
  jl = ""
  for (c = rx_nf[n]; c; c = rx_nx[c]) {
    if (rx_nx[c]) {
      p = rx_emit(rx_SPLIT, rx_pcn + 2, 0, 0, 0)
      rx_gen(c, dir)
      jl = jl "," rx_emit(rx_JMP, 0, 0, 0, 0)
      rx_b[p] = rx_pcn + 1
    } else rx_gen(c, dir)
  }
  nj = split(jl, rx_jv, ",")
  for (i = 2; i <= nj; i++) rx_a[rx_jv[i]] = rx_pcn + 1
}

function rx_gen_group(n, dir,   r, base, cnt, cur) {
  base = rx_gsp; cnt = 0; cur = n
  while (cur && rx_nk[cur] == 7) {
    r = ++rx_nreg
    rx_gsp++
    rx_gsN[rx_gsp] = cur; rx_gsR[rx_gsp] = r
    rx_emit(rx_GSTART, r, 0, 0, 0)
    cur = rx_nf[cur]
  }
  if (cur) rx_gen(cur, dir)
  while (rx_gsp > base) {
    cur = rx_gsN[rx_gsp]; r = rx_gsR[rx_gsp]
    rx_gsp--
    rx_emit(rx_GEND, rx_na[cur], r, 0, dir)
  }
}

function rx_gen_look(n,   p) {
  p = rx_emit(rx_LOOK, rx_nb[n], 0, 0, 0)
  rx_gen(rx_nf[n], rx_na[n] == 2 ? 1 : 0)
  rx_emit(rx_LOOKEND, 0, 0, 0, 0)
  rx_b[p] = rx_pcn + 1
}

function rx_gen_quant(n, dir,   mn, mx, c, ck, p, r, hd, pr) {
  mn = rx_na[n]; mx = rx_nb[n]; c = rx_nf[n]
  if (mx == 0) return
  if (mn == 1 && mx == 1) { rx_gen(c, dir); return }
  ck = rx_nk[c]
  if (ck == 2 || ck == 3 || ck == 4) {
    p = rx_emit(rx_SIMPLE, mn, mx, rx_nc[n], 0)
    rx_gen(c, dir)
    rx_d[p] = rx_pcn + 1
    return
  }
  r = ++rx_nreg
  rx_emit(rx_SETREG, r, 0, 0, 0)
  hd = rx_emit(rx_nc[n] ? rx_LOOPG : rx_LOOPL, r, mn, mx, 0)
  if (rx_ne[n] >= rx_nd[n]) rx_emit(rx_CLEAR, rx_nd[n], rx_ne[n], 0, 0)
  pr = 0
  if (rx_minlen(c) == 0) { pr = ++rx_nreg; rx_emit(rx_SETPOS, pr, 0, 0, 0) }
  rx_gen(c, dir)
  rx_emit(rx_LOOPEND, r, pr, mn, hd)
  rx_d[hd] = rx_pcn + 1
}

# ---------------------------------------------------------------- matcher

function rx_isw(u, ext) {
  if ((u >= 97 && u <= 122) || (u >= 65 && u <= 90) || (u >= 48 && u <= 57) || u == 95) return 1
  return ext && (u == 383 || u == 8490)
}

# Match one character-consuming instruction at pos; returns the new position or -1.
function rx_step1(pc, pos,   dir, u, v, w, op, b, lo, hi, mid, hit) {
  dir = rx_d[pc]
  if (dir == 0) {
    if (pos >= rx_n) return -1
    u = rx_u[pos + 1]; w = 1
    if (rx_uni && u >= 55296 && u < 56320 && pos + 1 < rx_n) {
      v = rx_u[pos + 2]
      if (v >= 56320 && v < 57344) { u = (u - 55296) * 1024 + v - 56320 + 65536; w = 2 }
    }
  } else {
    if (pos <= 0) return -1
    u = rx_u[pos]; w = 1
    if (rx_uni && u >= 56320 && u < 57344 && pos >= 2) {
      v = rx_u[pos - 1]
      if (v >= 55296 && v < 56320) { u = (v - 55296) * 1024 + u - 56320 + 65536; w = 2 }
    }
    w = -w
  }
  op = rx_op[pc]
  if (op == rx_CHAR) return u == rx_a[pc] ? pos + w : -1
  if (op == rx_ANY) {
    if (!rx_a[pc] && (u == 10 || u == 13 || u == 8232 || u == 8233)) return -1
    return pos + w
  }
  b = rx_ccb[rx_a[pc]]; lo = 1; hi = rx_ccn[rx_a[pc]]; hit = 0
  while (lo <= hi) {
    mid = int((lo + hi) / 2)
    if (u < rx_cclo[b + mid]) hi = mid - 1
    else if (u > rx_cchi[b + mid]) lo = mid + 1
    else { hit = 1; break }
  }
  if (rx_b[pc]) hit = !hit
  return hit ? pos + w : -1
}

# Forward greedy scan of one single-character instruction; returns the match count, leaving the end
# position in rx_se and the position after mn matches in rx_sm.  Class ranges are searched with a
# finger so ascending input (bulk property tests) costs O(1) per character.
function rx_sscan(apc, pos, mn, mx,   op, a, p, cnt, u, v, w, n, b, f, nn, lo, hi, mid, hit, inv, uni) {
  op = rx_op[apc]; a = rx_a[apc]; uni = rx_uni; n = rx_n
  inv = (op == rx_CLASS) ? rx_b[apc] : 0
  if (op == rx_CLASS) { b = rx_ccb[a]; nn = rx_ccn[a]; f = 1 }
  p = pos; cnt = 0; rx_sm = pos
  while (p < n && (mx < 0 || cnt < mx)) {
    u = rx_u[p + 1]; w = 1
    if (uni && u >= 55296 && u < 56320 && p + 1 < n) {
      v = rx_u[p + 2]
      if (v >= 56320 && v < 57344) { u = (u - 55296) * 1024 + v - 56320 + 65536; w = 2 }
    }
    if (op == rx_CHAR) { if (u != a) break }
    else if (op == rx_ANY) { if (!a && (u == 10 || u == 13 || u == 8232 || u == 8233)) break }
    else {
      hit = 0
      if (nn > 0) {
        if (u >= rx_cclo[b + f] && u <= rx_cchi[b + f]) hit = 1
        else if (f < nn && u >= rx_cclo[b + f + 1] && u <= rx_cchi[b + f + 1]) { f++; hit = 1 }
        else {
          lo = 1; hi = nn
          while (lo <= hi) {
            mid = int((lo + hi) / 2)
            if (u < rx_cclo[b + mid]) hi = mid - 1
            else if (u > rx_cchi[b + mid]) lo = mid + 1
            else { hit = 1; f = mid; break }
          }
        }
      }
      if (hit == inv) break
    }
    p += w; cnt++
    if (cnt == mn) rx_sm = p
  }
  rx_se = p
  return cnt
}

# Code point at 1-based unit index i (width in rx_cw).
function rx_cpat(i,   u, v) {
  u = rx_u[i]; rx_cw = 1
  if (rx_uni && u >= 55296 && u < 56320 && i < rx_n) {
    v = rx_u[i + 1]
    if (v >= 56320 && v < 57344) { u = (u - 55296) * 1024 + v - 56320 + 65536; rx_cw = 2 }
  }
  return u
}

# Run program prog at pos0 over the loaded input; captures in rx_cap, returns 1 on success.
function rx_run(prog, pos0,   pc, pos, op, ok, k, i, sp, cnt, mn, mx, p, q, mp, g, s0, ln, j, t, nb, slot, cur, w, st, en, a, b, u, v, uni) {
  rx_uni = rx_Puni[prog]; uni = rx_uni
  for (i = 0; i <= 2 * rx_Pncap[prog] + 1; i++) rx_cap[i] = -1
  pc = rx_Pstart[prog]; pos = pos0; sp = 0
  while (1) {
    ok = 1
    op = rx_op[pc]
    if (op <= 3) {
      q = rx_step1(pc, pos)
      if (q < 0) ok = 0
      else { pos = q; pc++ }
    }
    else if (op == rx_SPLIT) { sp++; rx_sk[sp] = 1; rx_s1[sp] = rx_b[pc]; rx_s2[sp] = pos; pc = rx_a[pc] }
    else if (op == rx_JMP) pc = rx_a[pc]
    else if (op == rx_GSTART) {
      a = rx_a[pc]
      sp++; rx_sk[sp] = 3; rx_s1[sp] = a; rx_s2[sp] = rx_reg[a]
      rx_reg[a] = pos; pc++
    }
    else if (op == rx_GEND) {
      s0 = rx_reg[rx_b[pc]]
      if (rx_d[pc] == 0) { st = s0; en = pos } else { st = pos; en = s0 }
      slot = 2 * rx_a[pc]
      sp++; rx_sk[sp] = 2; rx_s1[sp] = slot; rx_s2[sp] = rx_cap[slot]
      sp++; rx_sk[sp] = 2; rx_s1[sp] = slot + 1; rx_s2[sp] = rx_cap[slot + 1]
      rx_cap[slot] = st; rx_cap[slot + 1] = en
      pc++
    }
    else if (op == rx_SIMPLE) {
      mn = rx_a[pc]; mx = rx_b[pc]
      if (rx_c[pc]) {
        if (rx_d[pc + 1] == 0) { cnt = rx_sscan(pc + 1, pos, mn, mx); p = rx_se; mp = rx_sm }
        else {
          cnt = 0; p = pos; mp = pos
          while ((mx < 0 || cnt < mx) && (q = rx_step1(pc + 1, p)) >= 0) { p = q; cnt++; if (cnt == mn) mp = p }
        }
        if (cnt < mn) ok = 0
        else {
          if (cnt > mn) { sp++; rx_sk[sp] = rx_d[pc + 1] ? 5 : 4; rx_s1[sp] = rx_d[pc]; rx_s2[sp] = p; rx_s3[sp] = mp }
          pos = p; pc = rx_d[pc]
        }
      } else {
        p = pos
        for (cnt = 0; cnt < mn; cnt++) {
          q = rx_step1(pc + 1, p)
          if (q < 0) { ok = 0; break }
          p = q
        }
        if (ok) {
          if (mx < 0 || mn < mx) { sp++; rx_sk[sp] = 6; rx_s1[sp] = pc; rx_s2[sp] = p; rx_s3[sp] = mn }
          pos = p; pc = rx_d[pc]
        }
      }
    }
    else if (op == rx_LOOPG) {
      cnt = rx_reg[rx_a[pc]]
      if (cnt < rx_b[pc]) pc++
      else if (rx_c[pc] >= 0 && cnt >= rx_c[pc]) pc = rx_d[pc]
      else { sp++; rx_sk[sp] = 1; rx_s1[sp] = rx_d[pc]; rx_s2[sp] = pos; pc++ }
    }
    else if (op == rx_LOOPL) {
      cnt = rx_reg[rx_a[pc]]
      if (cnt < rx_b[pc]) pc++
      else if (rx_c[pc] >= 0 && cnt >= rx_c[pc]) pc = rx_d[pc]
      else { sp++; rx_sk[sp] = 1; rx_s1[sp] = pc + 1; rx_s2[sp] = pos; pc = rx_d[pc] }
    }
    else if (op == rx_LOOPEND) {
      a = rx_a[pc]; cnt = rx_reg[a]
      if (rx_b[pc] && cnt >= rx_c[pc] && pos == rx_reg[rx_b[pc]]) ok = 0
      else {
        sp++; rx_sk[sp] = 3; rx_s1[sp] = a; rx_s2[sp] = cnt
        rx_reg[a] = cnt + 1; pc = rx_d[pc]
      }
    }
    else if (op == rx_SETREG) {
      a = rx_a[pc]
      sp++; rx_sk[sp] = 3; rx_s1[sp] = a; rx_s2[sp] = rx_reg[a]
      rx_reg[a] = rx_b[pc]; pc++
    }
    else if (op == rx_SETPOS) {
      a = rx_a[pc]
      sp++; rx_sk[sp] = 3; rx_s1[sp] = a; rx_s2[sp] = rx_reg[a]
      rx_reg[a] = pos; pc++
    }
    else if (op == rx_CLEAR) {
      for (g = rx_a[pc]; g <= rx_b[pc]; g++) {
        slot = 2 * g
        if (rx_cap[slot] != -1) { sp++; rx_sk[sp] = 2; rx_s1[sp] = slot; rx_s2[sp] = rx_cap[slot]; rx_cap[slot] = -1 }
        if (rx_cap[slot + 1] != -1) { sp++; rx_sk[sp] = 2; rx_s1[sp] = slot + 1; rx_s2[sp] = rx_cap[slot + 1]; rx_cap[slot + 1] = -1 }
      }
      pc++
    }
    else if (op == rx_BOL) {
      if (pos == 0) pc++
      else if (rx_a[pc]) {
        u = rx_u[pos]
        if (u == 10 || u == 13 || u == 8232 || u == 8233) pc++
        else ok = 0
      } else ok = 0
    }
    else if (op == rx_EOL) {
      if (pos == rx_n) pc++
      else if (rx_a[pc]) {
        u = rx_u[pos + 1]
        if (u == 10 || u == 13 || u == 8232 || u == 8233) pc++
        else ok = 0
      } else ok = 0
    }
    else if (op == rx_WORDB || op == rx_NWORDB) {
      a = (pos > 0 && rx_isw(rx_u[pos], rx_a[pc])) ? 1 : 0
      b = (pos < rx_n && rx_isw(rx_u[pos + 1], rx_a[pc])) ? 1 : 0
      if ((a != b) == (op == rx_WORDB)) pc++
      else ok = 0
    }
    else if (op == rx_BEGIN) { if (pos == 0) pc++; else ok = 0 }
    else if (op == rx_END) { if (pos == rx_n) pc++; else ok = 0 }
    else if (op == rx_ENDNL) {
      u = rx_u[pos + 1]
      if (pos == rx_n) pc++
      else if (pos == rx_n - 1 && (u == 10 || u == 13 || u == 8232 || u == 8233)) pc++
      else if (pos == rx_n - 2 && u == 13 && rx_u[pos + 2] == 10) pc++
      else ok = 0
    }
    else if (op == rx_BREF) {
      g = rx_c[pc]
      if (g == 0) {
        nb = split(rx_bl[pc], rx_bt, "|")
        for (i = 2; i <= nb; i++) if (rx_cap[2 * rx_bt[i]] >= 0 && rx_cap[2 * rx_bt[i] + 1] >= 0) { g = rx_bt[i] + 0; break }
      }
      if (g == 0 || rx_cap[2 * g] < 0 || rx_cap[2 * g + 1] < 0) pc++
      else {
        s0 = rx_cap[2 * g]; ln = rx_cap[2 * g + 1] - s0
        if (rx_d[pc] == 0) { t = pos; if (t + ln > rx_n) ok = 0 }
        else { t = pos - ln; if (t < 0) ok = 0 }
        if (ok) {
          if (!rx_b[pc]) {
            j = 1
            while (j <= ln) {
              u = rx_u[s0 + j]; w = 1
              if (rx_uni && u >= 55296 && u < 56320 && j < ln) {
                v = rx_u[s0 + j + 1]
                if (v >= 56320 && v < 57344) { u = (u - 55296) * 1024 + v - 56320 + 65536; w = 2 }
              }
              v = rx_cpat(t + j)
              if (u != v) { ok = 0; break }
              j += w
            }
          } else {
            j = 1
            while (j <= ln) {
              u = rx_u[s0 + j]; w = 1
              if (rx_uni && u >= 55296 && u < 56320 && j < ln) {
                v = rx_u[s0 + j + 1]
                if (v >= 56320 && v < 57344) { u = (u - 55296) * 1024 + v - 56320 + 65536; w = 2 }
              }
              v = rx_cpat(t + j)
              if (u != v && rx_canon(u, rx_a[pc]) != rx_canon(v, rx_a[pc])) { ok = 0; break }
              j += w
            }
          }
        }
        if (ok) { pos = rx_d[pc] == 0 ? pos + ln : pos - ln; pc++ }
      }
    }
    else if (op == rx_LOOK) {
      sp++; rx_sk[sp] = 7; rx_s1[sp] = rx_b[pc]; rx_s2[sp] = pos; rx_s3[sp] = rx_a[pc]
      pc++
    }
    else if (op == rx_LOOKEND) {
      j = sp
      while (rx_sk[j] != 7) j--
      if (rx_s3[j]) {
        while (sp >= j) {
          if (rx_sk[sp] == 2) rx_cap[rx_s1[sp]] = rx_s2[sp]
          else if (rx_sk[sp] == 3) rx_reg[rx_s1[sp]] = rx_s2[sp]
          sp--
        }
        ok = 0
      } else {
        pos = rx_s2[j]; pc = rx_s1[j]
        t = j
        for (i = j + 1; i <= sp; i++) {
          k = rx_sk[i]
          if (k == 2 || k == 3) { rx_sk[t] = k; rx_s1[t] = rx_s1[i]; rx_s2[t] = rx_s2[i]; t++ }
        }
        sp = t - 1
      }
    }
    else if (op == rx_MATCH) { rx_cap[0] = pos0; rx_cap[1] = pos; return 1 }
    if (ok) continue
    # backtrack
    while (1) {
      if (sp == 0) return 0
      k = rx_sk[sp]
      if (k == 2) { rx_cap[rx_s1[sp]] = rx_s2[sp]; sp--; continue }
      if (k == 3) { rx_reg[rx_s1[sp]] = rx_s2[sp]; sp--; continue }
      if (k == 1) { pc = rx_s1[sp]; pos = rx_s2[sp]; sp--; break }
      if (k == 4) {
        cur = rx_s2[sp]; mp = rx_s3[sp]
        if (uni && cur - 2 >= mp && rx_u[cur] >= 56320 && rx_u[cur] < 57344 && rx_u[cur - 1] >= 55296 && rx_u[cur - 1] < 56320) cur -= 2
        else cur -= 1
        pos = cur; pc = rx_s1[sp]
        if (cur > mp) rx_s2[sp] = cur
        else sp--
        break
      }
      if (k == 5) {
        cur = rx_s2[sp]; mp = rx_s3[sp]
        if (uni && cur + 2 <= mp && rx_u[cur + 1] >= 55296 && rx_u[cur + 1] < 56320 && rx_u[cur + 2] >= 56320 && rx_u[cur + 2] < 57344) cur += 2
        else cur += 1
        pos = cur; pc = rx_s1[sp]
        if (cur < mp) rx_s2[sp] = cur
        else sp--
        break
      }
      if (k == 6) {
        a = rx_s1[sp]; cnt = rx_s3[sp]
        q = rx_step1(a + 1, rx_s2[sp])
        if (q < 0) { sp--; continue }
        cnt++
        if (rx_b[a] < 0 || cnt < rx_b[a]) { rx_s2[sp] = q; rx_s3[sp] = cnt }
        else sp--
        pos = q; pc = rx_d[a]
        break
      }
      # k == 7: lookaround marker reached by backtracking
      if (rx_s3[sp]) { pc = rx_s1[sp]; pos = rx_s2[sp]; sp--; break }
      sp--
    }
  }
}

# Find the first match at or after from; sticky restricts to from.  Sets rx_ms on success.
function rx_scan(prog, from, sticky,   i, fu, p0, uni) {
  fu = rx_Pfirst[prog]; uni = rx_Puni[prog]
  for (i = from; i <= rx_n; i++) {
    if (fu >= 0 && !sticky) {
      while (i < rx_n && rx_u[i + 1] != fu) i++
      if (i >= rx_n) return 0
    }
    p0 = i
    if (uni && i > 0 && i < rx_n && rx_u[i + 1] >= 56320 && rx_u[i + 1] < 57344 && rx_u[i] >= 55296 && rx_u[i] < 56320) p0 = i - 1
    if (rx_run(prog, p0)) { rx_ms = i; return 1 }
    if (sticky) return 0
    if (uni && i < rx_n && rx_u[i + 1] >= 55296 && rx_u[i + 1] < 56320 && i + 1 < rx_n && rx_u[i + 2] >= 56320 && rx_u[i + 2] < 57344) i++
  }
  return 0
}

# ---------------------------------------------------------------- abstract operations

function rx_isre(o) { return isobj(o) && Kind[o] == "RegExp" && (o in RxProg) }

function rx_coerce(v) {
  if (v == U || v == NIL) { fail("TypeError", "String.prototype method called on null or undefined"); return 0 }
  return 1
}

function rx_tolength(v,   x, n) {
  x = tonum(v)
  if (EX || x == NAN) return 0
  n = N[x]
  if (n <= 0) return 0
  if (n > 9007199254740991) return 9007199254740991
  return int(n)
}

# ToIntegerOrInfinity as a native double (infinities stay huge).
function rx_tointeger(v,   x, n) {
  x = tonum(v)
  if (EX || x == NAN) return 0
  n = N[x]
  if (n > 1e300) return 1e300
  if (n < -1e300) return -1e300
  return n < 0 ? -int(-n) : int(n)
}

function rx_touint32(v,   x, n) {
  x = tonum(v)
  if (EX || x == NAN || x == PINF || x == NINF) return 0
  n = N[x]
  n = n < 0 ? -int(-n) : int(n)
  n = n % 4294967296
  return n < 0 ? n + 4294967296 : n
}

function rx_key(i) { return str(sprintf("%.0f", i)) }

function rx_len(sid) { return length(rx_h(sid)) / 4 }

# Substring by code unit offsets.
function rx_sub(sid, s, e) { return str16(substr(rx_h(sid), s * 4 + 1, (e - s) * 4)) }

function rx_adv(sid, idx, uni,   h, u, v) {
  if (!uni) return idx + 1
  h = rx_h(sid)
  if (idx + 1 >= length(h) / 4) return idx + 1
  u = rx_unit(substr(h, idx * 4 + 1, 4))
  if (u >= 55296 && u < 56320) {
    v = rx_unit(substr(h, idx * 4 + 5, 4))
    if (v >= 56320 && v < 57344) return idx + 2
  }
  return idx + 1
}

# StringIndexOf over hex strings, aligned to code units; -1 when absent.
function rx_indexof(hs, hn, from,   off, p, a) {
  if (hn == "") return from <= length(hs) / 4 ? from : -1
  off = from * 4
  while (1) {
    p = index(substr(hs, off + 1), hn)
    if (!p) return -1
    a = off + p - 1
    if (a % 4 == 0) return a / 4
    off = a + 1
  }
}

function rx_iterres(v, done,   o) {
  o = obj(I[R, "Object.prototype"], "Object")
  define(o, str("value"), v, "wec"); define(o, str("done"), bool(done), "wec")
  return o
}

function rx_isregexp(v,   m) {
  if (!isobj(v)) return 0
  m = get(v, W["match"])
  if (EX) return 0
  if (m != U) return truth(m)
  return rx_isre(v)
}

# GetMethod(v, symbol): the function, U when absent; fails when not callable.
function rx_method(v, sym,   f) {
  f = get(v, sym)
  if (EX) return U
  if (f == U || f == NIL) return U
  if (!callable(f)) return fail("TypeError", "property is not a function")
  return f
}

function rx_species(o, def,   c, s) {
  c = get(o, str("constructor"))
  if (EX) return U
  if (c == U) return def
  if (!isobj(c)) return fail("TypeError", "constructor is not an object")
  s = get(c, W["species"])
  if (EX) return U
  if (s == U || s == NIL) return def
  if (isctor(s)) return s
  return fail("TypeError", "species is not a constructor")
}

function rx_alloc(proto,   o) {
  o = obj(proto, "RegExp")
  define(o, str("lastIndex"), U, "w")
  RxRealm[o] = R
  return o
}

# RegExpInitialize: compile pattern/flags (JS values) into o and reset lastIndex.
function rx_init(o, p, f,   ps, fs, ft, prog) {
  ps = (p == U) ? str("") : tostr(p)
  if (EX) return 0
  fs = (f == U) ? str("") : tostr(f)
  if (EX) return 0
  ft = text(fs)
  prog = rx_compile(ps, ft)
  if (!prog) { fail("SyntaxError", "Invalid regular expression: /" text(ps) "/" ft ": " rx_err); return 0 }
  RxSrc[o] = ps; RxFlg[o] = fs; RxFt[o] = ft; RxProg[o] = prog
  put(o, str("lastIndex"), num(0), 1)
  return EX ? 0 : o
}

function regex_check(rawPattern, rawFlags,   prog) {
  rx_boot()
  prog = rx_compile(str16(utf16(rawPattern)), rawFlags)
  return prog ? "" : "Invalid regular expression: /" rawPattern "/" rawFlags ": " rx_err
}

function regex_literal(rawPattern, rawFlags,   prog, o, ps) {
  rx_boot()
  ps = str16(utf16(rawPattern))
  prog = rx_compile(ps, rawFlags)
  if (!prog) return fail("SyntaxError", "Invalid regular expression: /" rawPattern "/" rawFlags ": " rx_err)
  o = rx_alloc(I[R, "RegExp.prototype"])
  RxSrc[o] = ps; RxFlg[o] = str(rawFlags); RxFt[o] = rawFlags; RxProg[o] = prog; RxLegacy[o] = 1
  put(o, str("lastIndex"), num(0), 1)
  return o
}

# RegExpCreate(p, f) with the current realm's %RegExp%.
function rx_create(p, f) {
  return rx_ctor(p, f, I[R, "RegExp"])
}

# ---------------------------------------------------------------- RegExpBuiltinExec

# Fast path for a whole Unicode character-class repetition, optionally anchored.
# cp_ranges supplies increasing code point runs in input order; an empty result
# means that the compact representation is unavailable.  Return -1 to fall back.
function rx_range_match(prog, sid,   pc, atom, endanchor, beginanchor, mn, mx, greedy, ranges, nr, i, dash, u, last, stop, width, b, nn, lo, hi, mid, nxt, hit, inv, count, start, pos, take, run) {
  if (!rx_Puni[prog] || rx_Pncap[prog]) return -1
  pc = rx_Pstart[prog]; beginanchor = 0; endanchor = 0
  if (rx_op[pc] == rx_BEGIN || (rx_op[pc] == rx_BOL && !rx_a[pc])) { beginanchor = 1; pc++ }
  if (rx_op[pc] != rx_SIMPLE) return -1
  mn = rx_a[pc]; mx = rx_b[pc]; greedy = rx_c[pc]; atom = pc + 1
  if (rx_op[atom] != rx_CLASS || rx_d[atom]) return -1
  pc = rx_d[pc]
  if (rx_op[pc] == rx_END || (rx_op[pc] == rx_EOL && !rx_a[pc])) { endanchor = 1; pc++ }
  if (rx_op[pc] != rx_MATCH || (endanchor && mx >= 0)) return -1
  ranges = cp_ranges(sid)
  if (ranges == "") return -1
  nr = split(ranges, rx_ranges, ",")
  b = rx_ccb[rx_a[atom]]; nn = rx_ccn[rx_a[atom]]; inv = rx_b[atom]
  pos = 0; start = 0; count = 0
  if (!endanchor && !greedy && mn == 0) return rx_range_success(0, 0)
  for (i = 1; i <= nr; i++) {
    dash = index(rx_ranges[i], "-")
    u = substr(rx_ranges[i], 1, dash - 1) + 0
    last = substr(rx_ranges[i], dash + 1) + 0
    while (u <= last) {
      width = u < 65536 ? 1 : 2
      stop = last
      if (u < 65536 && stop >= 65536) stop = 65535
      # Find the containing class range, or the next range's lower bound.
      lo = 1; hi = nn; hit = 0; nxt = nn + 1
      while (lo <= hi) {
        mid = int((lo + hi) / 2)
        if (u < rx_cclo[b + mid]) { nxt = mid; hi = mid - 1 }
        else if (u > rx_cchi[b + mid]) lo = mid + 1
        else { hit = 1; if (stop > rx_cchi[b + mid]) stop = rx_cchi[b + mid]; break }
      }
      if (!hit && nxt <= nn && stop >= rx_cclo[b + nxt]) stop = rx_cclo[b + nxt] - 1
      run = stop - u + 1
      if (hit != inv) {
        take = run
        if (!endanchor && mx >= 0 && take > mx - count) take = mx - count
        if (!endanchor && !greedy && take > mn - count) take = mn - count
        count += take; pos += take * width
        if (!endanchor && ((!greedy && count >= mn) || (mx >= 0 && count == mx)))
          return rx_range_success(start, pos)
        u += run
      } else {
        if (!endanchor && count >= mn) return rx_range_success(start, pos)
        if (beginanchor) return 0
        pos += run * width; start = pos; count = 0; u += run
      }
    }
  }
  if (count >= mn) return rx_range_success(start, pos)
  return 0
}

function rx_range_success(start, end) {
  rx_cap[0] = start; rx_cap[1] = end
  return 1
}

function rx_builtin(r, sid, noresult,   li, ft, glob, sticky, hasind, prog, n, ms, e, a, i, ncap, groups, matched, nm, v, idx, ig, mset, c0, c1, gn, fast) {
  li = rx_tolength(get(r, str("lastIndex")))
  if (EX) return U
  ft = RxFt[r]
  glob = index(ft, "g") > 0; sticky = index(ft, "y") > 0; hasind = index(ft, "d") > 0
  if (!glob && !sticky) li = 0
  prog = RxProg[r]
  fast = (!glob && !sticky) ? rx_range_match(prog, sid) : -1
  if (fast < 0) {
    rx_load(sid); n = rx_n
    fast = li <= n && rx_scan(prog, li, sticky)
  }
  if (!fast) {
    if (glob || sticky) { put(r, str("lastIndex"), num(0), 1); if (EX) return U }
    return NIL
  }
  ms = rx_cap[0]; e = rx_cap[1]; ncap = rx_Pncap[prog]
  if (glob || sticky) { put(r, str("lastIndex"), num(e), 1); if (EX) return U }
  if (RxRealm[r] == R && RxLegacy[r]) {
    LgBad[R] = 0; LgS[R] = sid; LgMs[R] = ms; LgMe[R] = e; LgN[R] = ncap
    for (i = 1; i <= 9; i++) { LgCs[R, i] = i <= ncap ? rx_cap[2 * i] : -1; LgCe[R, i] = i <= ncap ? rx_cap[2 * i + 1] : -1 }
    LgLs[R] = ncap > 0 ? rx_cap[2 * ncap] : -1; LgLe[R] = ncap > 0 ? rx_cap[2 * ncap + 1] : -1
    LgIn[R] = sid; LgInBad[R] = 0
  } else { LgBad[R] = 1; LgInBad[R] = 1 }
  if (noresult) return TRUE
  a = array()
  define(a, str("index"), num(ms), "wec")
  define(a, str("input"), sid, "wec")
  append(a, rx_sub(sid, rx_cap[0], e))
  groups = U
  if (rx_Pnamed[prog]) groups = obj(NIL, "Object")
  define(a, str("groups"), groups, "wec")
  mset = ""
  for (i = 1; i <= ncap; i++) {
    c0 = rx_cap[2 * i]; c1 = rx_cap[2 * i + 1]
    v = c0 < 0 ? U : rx_sub(sid, c0, c1)
    rx_gv[i] = v; rx_ge[i] = c0 < 0 ? -1 : c1; rx_gb[i] = c0
    append(a, v)
  }
  if (groups != U) {
    for (i = 1; i <= ncap; i++) {
      gn = rx_Pgn[prog, i]
      if (gn == "") continue
      if (index(mset, "|" gn "|")) continue
      define(groups, str(gn), rx_gv[i], "wec")
      if (rx_gv[i] != U) mset = mset "|" gn "|"
    }
  }
  if (hasind) {
    ig = array()
    define(a, str("indices"), ig, "wec")
    v = array(); append(v, num(rx_cap[0])); append(v, num(e)); append(ig, v)
    for (i = 1; i <= ncap; i++) {
      if (rx_gb[i] < 0) append(ig, U)
      else { v = array(); append(v, num(rx_gb[i])); append(v, num(rx_ge[i])); append(ig, v) }
    }
    idx = U
    if (rx_Pnamed[prog]) {
      idx = obj(NIL, "Object"); mset = ""
      for (i = 1; i <= ncap; i++) {
        gn = rx_Pgn[prog, i]
        if (gn == "") continue
        if (index(mset, "|" gn "|")) continue
        define(idx, str(gn), get(ig, rx_key(i)), "wec")
        if (rx_gb[i] >= 0) mset = mset "|" gn "|"
      }
    }
    define(ig, str("groups"), idx, "wec")
  }
  return a
}

# RegExpExec: user-visible exec lookup, falling back to the builtin.
function rx_exec(r, sid,   ex, res) {
  ex = get(r, str("exec"))
  if (EX) return U
  if (callable(ex)) {
    res = invoke(ex, r, 1, sid)
    if (EX) return U
    if (res != NIL && !isobj(res)) return fail("TypeError", "exec result must be an object or null")
    return res
  }
  if (!rx_isre(r)) return fail("TypeError", "RegExp exec called on incompatible receiver")
  return rx_builtin(r, sid, 0)
}

# ---------------------------------------------------------------- RegExp constructor and accessors

function rx_ctor(pat, fl, nt,   isre, newt, pc, src, flg, o) {
  isre = rx_isregexp(pat)
  if (EX) return U
  if (!nt) {
    newt = I[R, "RegExp"]
    if (isre && fl == U) {
      pc = get(pat, str("constructor"))
      if (EX) return U
      if (pc == newt) return pat
    }
  } else newt = nt
  if (rx_isre(pat)) { src = RxSrc[pat]; flg = (fl == U) ? RxFlg[pat] : fl }
  else if (isre) {
    src = get(pat, str("source")); if (EX) return U
    flg = (fl == U) ? get(pat, str("flags")) : fl; if (EX) return U
  } else { src = pat; flg = fl }
  o = rx_alloc(ordinary_proto(newt, "RegExp.prototype"))
  RxLegacy[o] = (newt == I[R, "RegExp"])
  return rx_init(o, src, flg) ? o : U
}

# RegExp.escape(string): escape every syntax-significant code point.
function rx_escape_fn(x,   h, n, i, u, v, out, cp, w) {
  if (T[x] != "string") return fail("TypeError", "RegExp.escape requires a string")
  h = rx_h(x); n = length(h) / 4; out = ""
  for (i = 1; i <= n; i++) {
    cp = u = rx_unit(substr(h, i * 4 - 3, 4)); w = 1
    if (u >= 55296 && u < 56320 && i < n) {
      v = rx_unit(substr(h, i * 4 + 1, 4))
      if (v >= 56320 && v < 57344) { cp = (u - 55296) * 1024 + v - 56320 + 65536; w = 2 }
    }
    if (i == 1 && ((cp >= 48 && cp <= 57) || (cp >= 65 && cp <= 90) || (cp >= 97 && cp <= 122))) out = out rx_xesc(cp)
    else out = out rx_escape_cp(cp, substr(h, i * 4 - 3, w * 4))
    i += w - 1
  }
  return str16(out)
}

# Hex digits of v as UTF-16 text: lower-case, padded to len digits.
function rx_hexdigits(v, len,   h, i, out) {
  h = rx_hex4(v)
  for (i = 5 - len; i <= 4; i++) out = out rx_hex4(ord[substr(h, i, 1)])
  return out
}

function rx_xesc(cp) { return "005c0078" rx_hexdigits(cp, 2) }
function rx_uesc(u) { return "005c0075" rx_hexdigits(u, 4) }

# One code point (hexu: hex of its code units) escaped for use in a pattern.
function rx_escape_cp(cp, hexu) {
  if (cp < 128 && cp > 0 && index("^$\\.*+?()[]{}|/", sprintf("%c", cp))) return "005c" hexu
  if (cp == 9) return "005c0074"
  if (cp == 10) return "005c006e"
  if (cp == 11) return "005c0076"
  if (cp == 12) return "005c0066"
  if (cp == 13) return "005c0072"
  if ((cp < 128 && cp > 0 && index(",-=<>#&!%:;@~'`\"", sprintf("%c", cp))) || rx_rhas(rx_SPACE, cp) || (cp >= 55296 && cp < 57344)) {
    if (cp <= 255) return rx_xesc(cp)
    if (cp < 65536) return rx_uesc(cp)
    return rx_uesc(55296 + int((cp - 65536) / 1024)) rx_uesc(56320 + (cp - 65536) % 1024)
  }
  return hexu
}

# EscapeRegExpPattern over the hex units of the source.
function rx_escape(sid, fl,   h, n, i, u, v, out, e, incls, vset) {
  h = rx_h(sid); n = length(h) / 4
  if (n == 0) return str("(?:)")
  out = ""; incls = 0; vset = index(fl, "v") > 0
  for (i = 1; i <= n; i++) {
    u = rx_unit(substr(h, i * 4 - 3, 4))
    if (u == 92 && i < n) {
      v = rx_unit(substr(h, i * 4 + 1, 4))
      e = rx_lt_escape(v)
      out = out (e != "" ? e : substr(h, i * 4 - 3, 8))
      i++
    }
    else if (u == 91) { if (incls == 0 || vset) incls++; out = out substr(h, i * 4 - 3, 4) }
    else if (u == 93) { if (incls > 0) incls--; out = out substr(h, i * 4 - 3, 4) }
    else if (u == 47) {
      if (incls > 0) out = out "002f"
      else out = out "005c002f"
    }
    else if ((e = rx_lt_escape(u)) != "") out = out e
    else out = out substr(h, i * 4 - 3, 4)
  }
  return str16(out)
}

# Hex of the escape sequence for a line terminator unit ("\n", "\u2028", ...), or "".
function rx_lt_escape(u) {
  if (u == 10) return "005c006e"
  if (u == 13) return "005c0072"
  if (u == 8232) return "005c0075003200300032" "0038"
  if (u == 8233) return "005c0075003200300032" "0039"
  return ""
}

# Value of a flag getter (RegExp.prototype.global etc.).
function rx_flag_get(name, self) {
  if (!isobj(self)) return fail("TypeError", "RegExp flag getter called on non-object")
  if (!rx_isre(self)) {
    if (self == I[R, "RegExp.prototype"]) return U
    return fail("TypeError", "RegExp flag getter called on incompatible receiver")
  }
  return bool(index(RxFt[self], rx_fch[name]) > 0)
}

function rx_flags_get(self,   i, v, res) {
  if (!isobj(self)) return fail("TypeError", "RegExp.prototype.flags getter called on non-object")
  res = ""
  for (i = 1; i <= 8; i++) {
    v = get(self, str(rx_fnm[i]))
    if (EX) return U
    if (truth(v)) res = res substr("dgimsuvy", i, 1)
  }
  return str(res)
}

function rx_source_get(self) {
  if (!isobj(self)) return fail("TypeError", "RegExp.prototype.source getter called on non-object")
  if (rx_isre(self)) return rx_escape(RxSrc[self], RxFt[self])
  if (self == I[R, "RegExp.prototype"]) return str("(?:)")
  return fail("TypeError", "RegExp.prototype.source getter called on incompatible receiver")
}

function rx_tostring(self,   p, f) {
  if (!isobj(self)) return fail("TypeError", "RegExp.prototype.toString called on non-object")
  p = tostr(get(self, str("source"))); if (EX) return U
  f = tostr(get(self, str("flags"))); if (EX) return U
  return str16("002f" rx_h(p) "002f" rx_h(f))
}

function rx_test(r, sid,   ex, res) {
  ex = get(r, str("exec"))
  if (EX) return U
  if (RxIsExec[ex] && rx_isre(r)) res = rx_builtin(r, sid, 1)
  else if (callable(ex)) {
    res = invoke(ex, r, 1, sid)
    if (!EX && res != NIL && !isobj(res)) return fail("TypeError", "exec result must be an object or null")
  } else {
    if (!rx_isre(r)) return fail("TypeError", "RegExp test called on incompatible receiver")
    res = rx_builtin(r, sid, 0)
  }
  if (EX) return U
  return bool(res != NIL)
}

function rx_compile_method(o, pat, fl,   src, flg) {
  if (!rx_isre(o)) return fail("TypeError", "RegExp.prototype.compile called on incompatible receiver")
  if (RxRealm[o] != R || !RxLegacy[o]) return fail("TypeError", "RegExp.prototype.compile not allowed on this object")
  if (rx_isre(pat)) {
    if (fl != U) return fail("TypeError", "flags must be undefined when pattern is a RegExp")
    src = RxSrc[pat]; flg = RxFlg[pat]
  } else { src = pat; flg = fl }
  return rx_init(o, src, flg) ? o : U
}

# ---------------------------------------------------------------- Symbol.match / search / split / matchAll

function rx_sym_match(rx, av,   s, ft, full, a, n, res, ms, li) {
  if (!isobj(rx)) return fail("TypeError", "RegExp.prototype[@@match] called on non-object")
  s = tostr(av); if (EX) return U
  ft = tostr(get(rx, str("flags"))); if (EX) return U
  ft = text(ft)
  if (!index(ft, "g")) return rx_exec(rx, s)
  full = index(ft, "u") || index(ft, "v")
  put(rx, str("lastIndex"), num(0), 1); if (EX) return U
  a = array(); n = 0
  while (1) {
    res = rx_exec(rx, s); if (EX) return U
    if (res == NIL) return n == 0 ? NIL : a
    ms = tostr(get(res, str("0"))); if (EX) return U
    append(a, ms)
    if (str_len(ms) == 0) {
      li = rx_tolength(get(rx, str("lastIndex"))); if (EX) return U
      put(rx, str("lastIndex"), num(rx_adv(s, li, full)), 1); if (EX) return U
    }
    n++
  }
}

function rx_sym_matchall(rx, av,   s, c, ft, m, li, it) {
  if (!isobj(rx)) return fail("TypeError", "RegExp.prototype[@@matchAll] called on non-object")
  s = tostr(av); if (EX) return U
  c = rx_species(rx, I[R, "RegExp"]); if (EX) return U
  ft = tostr(get(rx, str("flags"))); if (EX) return U
  m = vm_construct(c, c, 2, rx, ft); if (EX) return U
  li = rx_tolength(get(rx, str("lastIndex"))); if (EX) return U
  put(m, str("lastIndex"), num(li), 1); if (EX) return U
  ft = text(ft)
  it = obj(I[R, "RegExpStringIteratorPrototype"], "RegExpStringIterator")
  RxItR[it] = m; RxItS[it] = s; RxItG[it] = index(ft, "g") > 0
  RxItU[it] = (index(ft, "u") > 0 || index(ft, "v") > 0); RxItD[it] = 0
  return it
}

function rx_iter_next(it,   m, s, res, ms, li) {
  if (!isobj(it) || Kind[it] != "RegExpStringIterator") return fail("TypeError", "not a RegExp String Iterator")
  if (RxItD[it]) return rx_iterres(U, 1)
  m = RxItR[it]; s = RxItS[it]
  res = rx_exec(m, s); if (EX) return U
  if (res == NIL) { RxItD[it] = 1; return rx_iterres(U, 1) }
  if (!RxItG[it]) { RxItD[it] = 1; return rx_iterres(res, 0) }
  ms = tostr(get(res, str("0"))); if (EX) return U
  if (H[ms] == "") {
    li = rx_tolength(get(m, str("lastIndex"))); if (EX) return U
    put(m, str("lastIndex"), num(rx_adv(s, li, RxItU[it])), 1); if (EX) return U
  }
  return rx_iterres(res, 0)
}

function rx_sym_search(rx, av,   s, prev, cur, res) {
  if (!isobj(rx)) return fail("TypeError", "RegExp.prototype[@@search] called on non-object")
  s = tostr(av); if (EX) return U
  prev = get(rx, str("lastIndex")); if (EX) return U
  if (!same(prev, num(0))) { put(rx, str("lastIndex"), num(0), 1); if (EX) return U }
  res = rx_exec(rx, s); if (EX) return U
  cur = get(rx, str("lastIndex")); if (EX) return U
  if (!same(cur, prev)) { put(rx, str("lastIndex"), prev, 1); if (EX) return U }
  if (res == NIL) return num(-1)
  return get(res, str("index"))
}

function rx_sym_split(rx, av, limit,   s, c, ft, uni, nf, sp, a, lim, la, size, p, q, z, e, i, ncap, t, h) {
  if (!isobj(rx)) return fail("TypeError", "RegExp.prototype[@@split] called on non-object")
  s = tostr(av); if (EX) return U
  c = rx_species(rx, I[R, "RegExp"]); if (EX) return U
  ft = tostr(get(rx, str("flags"))); if (EX) return U
  ft = text(ft)
  uni = index(ft, "u") > 0 || index(ft, "v") > 0
  nf = index(ft, "y") ? ft : ft "y"
  sp = vm_construct(c, c, 2, rx, str(nf)); if (EX) return U
  a = array(); la = 0
  lim = (limit == U) ? 4294967295 : rx_touint32(limit)
  if (EX) return U
  if (lim == 0) return a
  size = rx_len(s)
  if (size == 0) {
    z = rx_exec(sp, s); if (EX) return U
    if (z != NIL) return a
    append(a, s)
    return a
  }
  p = 0; q = 0
  while (q < size) {
    put(sp, str("lastIndex"), num(q), 1); if (EX) return U
    z = rx_exec(sp, s); if (EX) return U
    if (z == NIL) { q = rx_adv(s, q, uni); continue }
    e = rx_tolength(get(sp, str("lastIndex"))); if (EX) return U
    if (e > size) e = size
    if (e == p) { q = rx_adv(s, q, uni); continue }
    append(a, rx_sub(s, p, q)); la++
    if (la == lim) return a
    p = e
    ncap = rx_tolength(get(z, str("length"))); if (EX) return U
    ncap = ncap > 0 ? ncap - 1 : 0
    for (i = 1; i <= ncap; i++) {
      t = get(z, rx_key(i)); if (EX) return U
      append(a, t); la++
      if (la == lim) return a
    }
    q = p
  }
  append(a, rx_sub(s, p, size))
  return a
}

# ---------------------------------------------------------------- Symbol.replace and GetSubstitution

# GetSubstitution: caps in rx_cs[d,1..ncap] (string ids or U); named is U or an object.
function rx_subst(matched, sid, position, d, ncap, named, repl,   rh, n, i, u, v, w, out, dg, idx, gt, j, name, c, mh, sh, mlen) {
  rh = rx_h(repl); n = length(rh) / 4
  mh = rx_h(matched); mlen = length(mh) / 4
  sh = rx_h(sid)
  out = ""
  for (i = 1; i <= n; i++) {
    u = rx_unit(substr(rh, i * 4 - 3, 4))
    if (u != 36 || i == n) { out = out substr(rh, i * 4 - 3, 4); continue }
    v = rx_unit(substr(rh, i * 4 + 1, 4))
    if (v == 36) { out = out "0024"; i++ }
    else if (v == 38) { out = out mh; i++ }
    else if (v == 96) { out = out substr(sh, 1, position * 4); i++ }
    else if (v == 39) {
      if (position + mlen < length(sh) / 4) out = out substr(sh, (position + mlen) * 4 + 1)
      i++
    }
    else if (v >= 48 && v <= 57) {
      idx = v - 48; dg = 1
      if (i + 2 <= n) {
        w = rx_unit(substr(rh, i * 4 + 5, 4))
        if (w >= 48 && w <= 57) {
          if (idx * 10 + w - 48 <= ncap) { idx = idx * 10 + w - 48; dg = 2 }
          else if (idx * 10 + w - 48 == 0) dg = 2
        }
      }
      if (idx >= 1 && idx <= ncap) {
        c = rx_cs[d, idx]
        if (c != U) out = out rx_h(c)
        i += dg
      } else {
        out = out substr(rh, i * 4 - 3, 4 * (1 + dg)); i += dg
      }
    }
    else if (v == 60) {
      if (named == U) { out = out "0024003c"; i++ }
      else {
        gt = 0
        for (j = i + 2; j <= n; j++) if (rx_unit(substr(rh, j * 4 - 3, 4)) == 62) { gt = j; break }
        if (!gt) { out = out "0024003c"; i++ }
        else {
          name = str16(substr(rh, (i + 2) * 4 - 3, (gt - i - 2) * 4))
          c = get(named, name)
          if (EX) return ""
          if (c != U) { c = tostr(c); if (EX) return ""; out = out rx_h(c) }
          i = gt
        }
      }
    }
    else out = out "0024"
    if (length(out) > 33554432) { fail("RangeError", "Invalid string length"); return "" }
  }
  return str16(out)
}

function rx_replace_call(rx, av, rv,   d, r) {
  d = ++rx_depth
  r = rx_sym_replace(rx, av, rv, d)
  rx_depth--
  return r
}

function rx_sym_replace(rx, av, rv, d,   s, len, fnr, ft, glob, full, n, res, ms, li, k, rl, ncap, matched, mlen, position, j, c, named, repl, acc, nextpos, h, base, v) {
  if (!isobj(rx)) return fail("TypeError", "RegExp.prototype[@@replace] called on non-object")
  s = tostr(av); if (EX) return U
  len = rx_len(s); h = rx_h(s)
  fnr = callable(rv)
  if (!fnr) { rv = tostr(rv); if (EX) return U }
  ft = tostr(get(rx, str("flags"))); if (EX) return U
  ft = text(ft)
  glob = index(ft, "g") > 0
  if (glob) {
    full = index(ft, "u") > 0 || index(ft, "v") > 0
    put(rx, str("lastIndex"), num(0), 1); if (EX) return U
  }
  n = 0
  while (1) {
    res = rx_exec(rx, s); if (EX) return U
    if (res == NIL) break
    rx_rr[d, ++n] = res
    if (!glob) break
    ms = tostr(get(res, str("0"))); if (EX) return U
    if (str_len(ms) == 0) {
      li = rx_tolength(get(rx, str("lastIndex"))); if (EX) return U
      put(rx, str("lastIndex"), num(rx_adv(s, li, full)), 1); if (EX) return U
    }
  }
  acc = ""; nextpos = 0
  for (k = 1; k <= n; k++) {
    res = rx_rr[d, k]
    rl = rx_tolength(get(res, str("length"))); if (EX) return U
    ncap = rl > 1 ? rl - 1 : 0
    matched = tostr(get(res, str("0"))); if (EX) return U
    mlen = rx_len(matched)
    position = rx_tointeger(get(res, str("index"))); if (EX) return U
    if (position < 0) position = 0
    if (position > len) position = len
    for (j = 1; j <= ncap; j++) {
      c = get(res, rx_key(j)); if (EX) return U
      if (c != U) { c = tostr(c); if (EX) return U }
      rx_cs[d, j] = c
    }
    named = get(res, str("groups")); if (EX) return U
    if (fnr) {
      base = SP
      push(matched)
      for (j = 1; j <= ncap; j++) push(rx_cs[d, j])
      push(num(position)); push(s)
      if (named != U) push(named)
      v = vm_apply(rv, U, base, SP - base, 0)
      SP = base
      if (EX) return U
      repl = tostr(v); if (EX) return U
    } else {
      if (named != U) { named = box(named); if (EX) return U }
      repl = rx_subst(matched, s, position, d, ncap, named, rv)
      if (EX) return U
    }
    if (position >= nextpos) {
      acc = acc substr(h, nextpos * 4 + 1, (position - nextpos) * 4) rx_h(repl)
      nextpos = position + mlen
    }
  }
  if (nextpos >= len) return str16(acc)
  return str16(acc substr(h, nextpos * 4 + 1))
}

# ---------------------------------------------------------------- String.prototype methods

function rx_str_match(self, rxarg,   m, s, r, f) {
  if (!rx_coerce(self)) return U
  if (isobj(rxarg)) {
    m = rx_method(rxarg, W["match"]); if (EX) return U
    if (m != U) return invoke(m, rxarg, 1, self)
  }
  s = tostr(self); if (EX) return U
  r = rx_create(rxarg, U); if (EX) return U
  f = get(r, W["match"]); if (EX) return U
  return invoke(f, r, 1, s)
}

function rx_str_matchall(self, rxarg,   m, s, r, f, flags, isre) {
  if (!rx_coerce(self)) return U
  if (isobj(rxarg)) {
    isre = rx_isregexp(rxarg); if (EX) return U
    if (isre) {
      flags = get(rxarg, str("flags")); if (EX) return U
      if (flags == U || flags == NIL) return fail("TypeError", "flags is null or undefined")
      flags = tostr(flags); if (EX) return U
      if (!index(text(flags), "g")) return fail("TypeError", "matchAll must be called with a global RegExp")
    }
    m = rx_method(rxarg, W["matchAll"]); if (EX) return U
    if (m != U) return invoke(m, rxarg, 1, self)
  }
  s = tostr(self); if (EX) return U
  r = rx_create(rxarg, str("g")); if (EX) return U
  f = get(r, W["matchAll"]); if (EX) return U
  return invoke(f, r, 1, s)
}

function rx_str_search(self, rxarg,   m, s, r, f) {
  if (!rx_coerce(self)) return U
  if (isobj(rxarg)) {
    m = rx_method(rxarg, W["search"]); if (EX) return U
    if (m != U) return invoke(m, rxarg, 1, self)
  }
  s = tostr(self); if (EX) return U
  r = rx_create(rxarg, U); if (EX) return U
  f = get(r, W["search"]); if (EX) return U
  return invoke(f, r, 1, s)
}

function rx_str_replace(self, sv, rv, all,   m, s, ss, fnr, hs, hn, sl, pos, advance, positions, np, i, repl, acc, last, v, base, d, isre, flags) {
  if (!rx_coerce(self)) return U
  if (isobj(sv)) {
    if (all) {
      isre = rx_isregexp(sv); if (EX) return U
      if (isre) {
        flags = get(sv, str("flags")); if (EX) return U
        if (flags == U || flags == NIL) return fail("TypeError", "flags is null or undefined")
        flags = tostr(flags); if (EX) return U
        if (!index(text(flags), "g")) return fail("TypeError", "replaceAll must be called with a global RegExp")
      }
    }
    m = rx_method(sv, W["replace"]); if (EX) return U
    if (m != U) return invoke(m, sv, 2, self, rv)
  }
  s = tostr(self); if (EX) return U
  ss = tostr(sv); if (EX) return U
  fnr = callable(rv)
  if (!fnr) { rv = tostr(rv); if (EX) return U }
  hs = rx_h(s); hn = rx_h(ss); sl = rx_len(ss)
  d = ++rx_depth
  np = 0
  pos = rx_indexof(hs, hn, 0)
  advance = sl > 1 ? sl : 1
  while (pos >= 0) {
    rx_rp[d, ++np] = pos
    if (!all) break
    pos = rx_indexof(hs, hn, pos + advance)
  }
  acc = ""; last = 0
  for (i = 1; i <= np; i++) {
    pos = rx_rp[d, i]
    if (fnr) {
      base = SP
      push(ss); push(num(pos)); push(s)
      v = vm_apply(rv, U, base, 3, 0)
      SP = base
      if (!EX) repl = tostr(v)
      if (EX) { rx_depth--; return U }
    } else {
      repl = rx_subst(ss, s, pos, d, 0, U, rv)
      if (EX) { rx_depth--; return U }
    }
    acc = acc substr(hs, last * 4 + 1, (pos - last) * 4) rx_h(repl)
    last = pos + sl
  }
  rx_depth--
  if (np == 0) return s
  if (last < length(hs) / 4) acc = acc substr(hs, last * 4 + 1)
  return str16(acc)
}

function rx_str_split(self, sep, limit,   m, s, lim, r, a, hs, size, hr, rl, p, q, i, cnt) {
  if (!rx_coerce(self)) return U
  if (isobj(sep)) {
    m = rx_method(sep, W["split"]); if (EX) return U
    if (m != U) return invoke(m, sep, 2, self, limit)
  }
  s = tostr(self); if (EX) return U
  lim = (limit == U) ? 4294967295 : rx_touint32(limit)
  if (EX) return U
  r = tostr(sep); if (EX) return U
  a = array()
  if (lim == 0) return a
  if (sep == U) { append(a, s); return a }
  hs = rx_h(s); size = length(hs) / 4
  hr = rx_h(r); rl = length(hr) / 4
  if (size == 0) {
    if (rl > 0) append(a, s)
    return a
  }
  if (rl == 0) {
    for (i = 0; i < size && i < lim; i++) append(a, str16(substr(hs, i * 4 + 1, 4)))
    return a
  }
  p = 0; cnt = 0
  q = rx_indexof(hs, hr, 0)
  while (q >= 0) {
    append(a, str16(substr(hs, p * 4 + 1, (q - p) * 4))); cnt++
    if (cnt >= lim) return a
    p = q + rl
    q = rx_indexof(hs, hr, p)
  }
  append(a, str16(substr(hs, p * 4 + 1)))
  return a
}

# ---------------------------------------------------------------- legacy static properties (RegExp.$1, input, ...)

function rx_lg_sub(a, b) { return rx_sub(LgS[R], a, b) }

function rx_lg_get(which, self,   i) {
  if (self != I[R, "RegExp"]) return fail("TypeError", "legacy RegExp static accessed on incompatible receiver")
  if (which == "input") {
    if (LgInBad[R]) return fail("TypeError", "legacy RegExp static is not available")
    return LgIn[R] ? LgIn[R] : str("")
  }
  if (LgBad[R]) return fail("TypeError", "legacy RegExp static is not available")
  if (!LgS[R]) return str("")
  if (which == "lastMatch") return rx_lg_sub(LgMs[R], LgMe[R])
  if (which == "leftContext") return rx_lg_sub(0, LgMs[R])
  if (which == "rightContext") return rx_lg_sub(LgMe[R], rx_len(LgS[R]))
  if (which == "lastParen") return LgLs[R] < 0 ? str("") : rx_lg_sub(LgLs[R], LgLe[R])
  i = which + 0
  return LgCs[R, i] < 0 ? str("") : rx_lg_sub(LgCs[R, i], LgCe[R, i])
}

function rx_lg_set(self, v,   s) {
  if (self != I[R, "RegExp"]) return fail("TypeError", "legacy RegExp static set on incompatible receiver")
  s = tostr(v)
  if (EX) return U
  LgIn[R] = s; LgInBad[R] = 0
  return U
}

# ---------------------------------------------------------------- installation and dispatch

function regex_init(   c, p, f, i, n, w, k, names, pn, ip, sp, g, s) {
  rx_boot()
  c = ctor("RegExp", 2); p = I[R, "RegExp.prototype"]
  accessor(c, W["species"], native("RegExp.species", "get [Symbol.species]", 0), U, "c")
  f = method(p, "exec", "RegExp.prototype.exec", 1); RxIsExec[f] = 1
  method(p, "test", "RegExp.prototype.test", 1)
  method(p, "toString", "RegExp.prototype.toString", 0)
  method(p, "compile", "RegExp.prototype.compile", 2)
  method(c, "escape", "RegExp.escape", 1)
  accessor(p, str("flags"), native("RegExp.prototype.flags", "get flags", 0), U, "c")
  accessor(p, str("source"), native("RegExp.prototype.source", "get source", 0), U, "c")
  for (i = 1; i <= 8; i++) {
    k = rx_fnm[i]
    accessor(p, str(k), native("RegExp.prototype." k, "get " k, 0), U, "c")
  }
  define(p, W["match"], native("RegExp.prototype.@@match", "[Symbol.match]", 1), "wc")
  define(p, W["matchAll"], native("RegExp.prototype.@@matchAll", "[Symbol.matchAll]", 1), "wc")
  define(p, W["replace"], native("RegExp.prototype.@@replace", "[Symbol.replace]", 2), "wc")
  define(p, W["search"], native("RegExp.prototype.@@search", "[Symbol.search]", 1), "wc")
  define(p, W["split"], native("RegExp.prototype.@@split", "[Symbol.split]", 2), "wc")
  ip = obj(I[R, "Iterator.prototype"], "Object")
  I[R, "RegExpStringIteratorPrototype"] = ip
  method(ip, "next", "RegExpStringIterator.prototype.next", 0)
  define(ip, W["toStringTag"], str("RegExp String Iterator"), "c")
  sp = I[R, "String.prototype"]
  method(sp, "match", "String.prototype.match", 1)
  method(sp, "matchAll", "String.prototype.matchAll", 1)
  method(sp, "replace", "String.prototype.replace", 2)
  method(sp, "replaceAll", "String.prototype.replaceAll", 2)
  method(sp, "search", "String.prototype.search", 1)
  method(sp, "split", "String.prototype.split", 2)
  # legacy static accessors: name -> slot
  n = split("input:input $_:input lastMatch:lastMatch $&:lastMatch lastParen:lastParen $+:lastParen leftContext:leftContext $`:leftContext rightContext:rightContext $':rightContext $1:1 $2:2 $3:3 $4:4 $5:5 $6:6 $7:7 $8:8 $9:9", w, " ")
  for (i = 1; i <= n; i++) {
    k = substr(w[i], 1, index(w[i], ":") - 1); s = substr(w[i], index(w[i], ":") + 1)
    g = native("RegExp.legacy.get." s, "get " k, 0)
    accessor(c, str(k), g, (s == "input") ? native("RegExp.legacy.set.input", "set " k, 1) : U, "c")
  }
}

function regex_call(name, self, argc, base, nt,   x, y, z, k) {
  x = arg(base, argc, 1); y = arg(base, argc, 2)
  if (substr(name, 1, 6) == "RegExp") {
    if (name == "RegExp") return rx_ctor(x, y, nt)
    if (name == "RegExp.species") return self
    if (name == "RegExp.escape") return rx_escape_fn(x)
    if (name == "RegExp.prototype.exec") {
      if (!rx_isre(self)) return fail("TypeError", "RegExp.prototype.exec called on incompatible receiver")
      x = tostr(x); if (EX) return U
      return rx_builtin(self, x, 0)
    }
    if (name == "RegExp.prototype.test") {
      if (!isobj(self)) return fail("TypeError", "RegExp.prototype.test called on non-object")
      x = tostr(x); if (EX) return U
      return rx_test(self, x)
    }
    if (name == "RegExp.prototype.toString") return rx_tostring(self)
    if (name == "RegExp.prototype.compile") return rx_compile_method(self, x, y)
    if (name == "RegExp.prototype.flags") return rx_flags_get(self)
    if (name == "RegExp.prototype.source") return rx_source_get(self)
    if (name == "RegExp.prototype.@@match") return rx_sym_match(self, x)
    if (name == "RegExp.prototype.@@matchAll") return rx_sym_matchall(self, x)
    if (name == "RegExp.prototype.@@replace") return rx_replace_call(self, x, y)
    if (name == "RegExp.prototype.@@search") return rx_sym_search(self, x)
    if (name == "RegExp.prototype.@@split") return rx_sym_split(self, x, y)
    if (name == "RegExpStringIterator.prototype.next") return rx_iter_next(self)
    if (substr(name, 1, 18) == "RegExp.legacy.get.") return rx_lg_get(substr(name, 19), self)
    if (name == "RegExp.legacy.set.input") return rx_lg_set(self, x)
    k = substr(name, 18)
    if (substr(name, 1, 17) == "RegExp.prototype." && (k in rx_fch)) return rx_flag_get(k, self)
    return 0
  }
  if (substr(name, 1, 17) == "String.prototype.") {
    k = substr(name, 18)
    if (k == "match") return rx_str_match(self, x)
    if (k == "matchAll") return rx_str_matchall(self, x)
    if (k == "search") return rx_str_search(self, x)
    if (k == "replace") return rx_str_replace(self, x, y, 0)
    if (k == "replaceAll") return rx_str_replace(self, x, y, 1)
    if (k == "split") return rx_str_split(self, x, y)
  }
  return 0
}
