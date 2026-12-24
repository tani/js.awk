BEGIN {
    Manifest=ENVIRON["JS262_MANIFEST"]
    Result=ENVIRON["JS262_RESULT"]
    Events=ENVIRON["JS262_EVENTS"]
    Goal="script"
    if (Manifest!="") {
        if (!Result || !Events || ARGC!=1) fatal("invalid Test262 configuration")
    } else {
        if (ARGC>2 || Result!="" || Events!="") fatal("usage: awk -f js.awk [file.js]")
        if (ENVIRON["JS_AWK_HOST"]!="" && ENVIRON["JS_AWK_HOST"]!="none") fatal("unsupported host profile")
        Entry=ARGV[1]
    }
    io_init()
    if (Manifest!="") manifest_read()
    SP=FP=0
    init_values()
    Realm[0]=R=js_realm(0)
    if (FAULT || EX) fatal("realm initialization: " FAULT)
    for (pidx=1;pidx<=PreloadCount;pidx++) execute_file(Preload[pidx],"script",0,1)
    execute_file(Entry,Goal,StrictPrefix,0)
    finish(0,"OK")
}
function manifest_read(   rec,fields,n) {
    while ((getline rec < Manifest)>0) {
        if (split(rec,fields,"\t")!=2) fatal("malformed manifest")
        if (fields[1]=="ENTRY") Entry=unhex(fields[2])
        else if (fields[1]=="GOAL") Goal=fields[2]
        else if (fields[1]=="STRICT") StrictPrefix=fields[2]+0
        else if (fields[1]=="PRELOAD") Preload[++PreloadCount]=unhex(fields[2])
        else fatal("unknown manifest field")
    }
    close(Manifest)
    if (!Entry || (Goal!="script" && Goal!="module")) fatal("missing entry or invalid parse goal")
}
function execute_file(path,goal,prefix,preload,   source,u,result) {
    CurrentFile=path=="" ? "<stdin>" : path
    source=read_bytes(path)
    if (host_error!="") fatal(CurrentFile ": " host_error)
    if (prefix) source="\"use strict\";\n" source
    ERRLINE=1
    u=js_parse(source,goal,R)
    check_error("parse",preload)
    if (!u) fatal("missing parse result")
    UnitFile[u]=path
    if (goal=="module") {
        js_link(u,R)
        check_error("resolution",preload)
    }
    result=js_run(u,R)
    if (HasTLA[u]) ModuleEvalP[u]=result
    if (!EX && !FAULT && !preload) {
        gc_job_end()
        drain_jobs()
        if (ModuleEvalP[u] && !EX && !FAULT) {
            if (PromiseState[result]=="rejected") EX=PromiseResult[result]
            else if (PromiseState[result]!="fulfilled") fatal(CurrentFile ": pending module evaluation")
        }
    }
    check_error("runtime",preload)
}
function check_error(phase,preload,    v,name,msg,diag) {
    if (!EX && !FAULT) return
    diag=CurrentFile ":" ERRLINE ": " phase ": "
    if (FAULT) fatal(diag FAULT)
    v=EX; EX=0
    if (v!=U && v!=NIL) {
        name=get(v,str("constructor"))
        if (isobj(name)) name=get(name,str("name"))
    }
    if (T[name]!="string") name=str("")
    if (isobj(v)) msg=get(v,str("message"))
    else msg=tostr(v)
    diag=diag text(name) (T[msg]=="string" ? ": " text(msg) : "")
    if (preload || FAULT || EX) fatal((preload?"preload: ":"") diag)
    print diag > "/dev/stderr"
    finish(1,"THROW\t" phase "\t" str_hex(name))
}
function unsupported(msg) {
    if (!FAULT) FAULT="unsupported: " msg
    return U
}
function fatal(msg) {
    gsub(/[\r\n\t]/," ",msg)
    print msg > "/dev/stderr"
    finish(2,"ERROR\t" msg)
}
function finish(code,record) {
    if (FIFO!="") {
        close(FIFO)
        if (close(HostCmd)!=0) { code=2; record="ERROR\thost failed" }
    }
    if (Events!="") close(Events)
    if (Result!="") { print record > Result; close(Result) }
    exit code
}
# The service inherits stdin. Neither source text nor filenames enter a shell.
function io_init(    i,c) {
    for (i=0;i<256;i++) {
        c=sprintf("%c",i)
        ord[c]=i
        Octet[c]=sprintf("%02x",i)
        Byte[Octet[c]]=c
    }
    HostCmd="exec jsawk-host"
    if ((HostCmd | getline FIFO) != 1 || FIFO !~ /^\//) fatal("cannot start jsawk-host")
    ReplyFIFO=FIFO ".reply"
    # Pair the endpoints before processing anything that may exit early.
    printf "%s","" > FIFO
}
function hex(s,   i,r) {
    for (i=1;i<=length(s);i++) r=r Octet[substr(s,i,1)]
    return r
}
function unhex(s,   i,r) {
    for (i=1;i<=length(s);i+=2) r=r Byte[substr(s,i,2)]
    return r
}
function hexnum(s,   i,r) {
    s=tolower(s)
    for (i=1;i<=length(s);i++) r=r*16+index("0123456789abcdef",substr(s,i,1))-1
    return r+0
}
function host_request(request,   reply,extra) {
    print request > FIFO
    fflush(FIFO)
    if ((getline reply < ReplyFIFO) != 1) fatal("host disconnected")
    # Wait for the writer to close before re-opening for the next request.
    # Otherwise the next read may join this writer and see premature EOF.
    if ((getline extra < ReplyFIFO) != 0) fatal("invalid host framing")
    close(ReplyFIFO)
    host_error=""
    if (substr(reply,1,4)=="ERR\t") { host_error=substr(reply,5); return "" }
    if (substr(reply,1,3)!="OK\t") fatal("malformed host response")
    return substr(reply,4)
}
function read_bytes(path,   data) {
    data=host_request("READ\t" hex(path))
    return unhex(data)
}
function output(sid) {
    if (Events!="") print str_hex(sid) > Events
    print text(sid)
    fflush()
}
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
# number.awk: exact Number <-> text conversion for the JS engine.
# Raw (ASCII) text in, raw text out; all digit work is done on decimal strings.
# Shortest round-trip digits and exact binary expansions come from libc
# printf/strtod (identical under mawk and gawk); rounding is done here.
# Private state: v_e10 (decimal exponent of the last digit string returned).

# String of k copies of s.
function v_rep(s, k,   r) {
  r = ""
  while (k > 0) {
    if (k % 2) r = r s
    k = int(k / 2)
    if (k > 0) s = s s
  }
  return r
}

# 2^e as a double, exact for -1074 <= e <= 1023, inf above (awk's ^ is
# inexact for negative exponents under gawk, so halve repeatedly instead).
function v_p2(e) {
  if (e > 1024) e = 1024
  if (e < -1074) return 0
  if (e >= 0) return 2 ^ e
  return 0.5 ^ (-e)
}

# Sign test that distinguishes -0 (x is a native double).
function v_isneg(x) {
  if (x < 0) return 1
  if (x == 0) return sprintf("%g", x) == "-0"
  return 0
}

# Shortest digits that round-trip for finite x > 0.  Sets v_e10 so that
# x = d.ddd * 10^v_e10.  Trailing zeros are stripped.
function v_shortest(x,   lo, hi, mid, s, i, d, n) {
  lo = 1; hi = 17
  while (lo < hi) {
    mid = int((lo + hi) / 2)
    s = sprintf("%." (mid - 1) "e", x)
    if (s + 0 == x) hi = mid
    else lo = mid + 1
  }
  s = sprintf("%." (lo - 1) "e", x)
  i = index(s, "e")
  v_e10 = substr(s, i + 1) + 0
  d = substr(s, 1, 1) substr(s, 3, i - 3)
  n = length(d)
  while (n > 1 && substr(d, n, 1) == "0") n--
  return substr(d, 1, n)
}

# Exact decimal digits of finite x > 0 (a double has <= 767 significant
# digits).  Sets v_e10 as above.
function v_exact(x,   s, i, d, n) {
  s = sprintf("%.800e", x)
  i = index(s, "e")
  v_e10 = substr(s, i + 1) + 0
  d = substr(s, 1, 1) substr(s, 3, i - 3)
  n = length(d)
  while (n > 1 && substr(d, n, 1) == "0") n--
  return substr(d, 1, n)
}

# Round digit string d to n >= 1 digits, ties up; pads with zeros.  If the
# rounding carries out of the leading digit, v_e10 is incremented.
function v_round(d, n,   r, i) {
  if (length(d) <= n) return d v_rep("0", n - length(d))
  r = substr(d, 1, n)
  if (substr(d, n + 1, 1) + 0 < 5) return r
  i = n
  while (i >= 1 && substr(r, i, 1) == "9") i--
  if (i == 0) {
    v_e10++
    return "1" v_rep("0", n - 1)
  }
  return substr(r, 1, i - 1) (substr(r, i, 1) + 1) v_rep("0", n - i)
}

# Number::toString(x) for any double (radix 10).
function numstr(x,   neg, d, k, n, e) {
  if (x != x) return "NaN"
  if (x == 0) return sprintf("%g", x) ~ /nan/ ? "NaN" : "0"
  if (x < 0) return "-" numstr(-x)
  if (x > 1.7976931348623157e308) return "Infinity"
  if (x == int(x) && x < 9007199254740992) return sprintf("%.0f", x)
  d = v_shortest(x)
  k = length(d)
  n = v_e10 + 1
  if (k <= n && n <= 21) return d v_rep("0", n - k)
  if (0 < n && n <= 21) return substr(d, 1, n) "." substr(d, n + 1)
  if (-6 < n && n <= 0) return "0." v_rep("0", -n) d
  e = n - 1
  return substr(d, 1, 1) (k > 1 ? "." substr(d, 2) : "") "e" (e < 0 ? "-" : "+") (e < 0 ? -e : e)
}

# Number.prototype.toFixed core: finite x, |x| < 1e21, 0 <= f <= 100.
function num_fixed(x, f,   neg, d, e, keep, n, s) {
  neg = x < 0
  if (neg) x = -x
  if (x == 0) {
    s = "0"
    if (f > 0) s = s "." v_rep("0", f)
    return s
  }
  d = v_exact(x)
  e = v_e10
  keep = e + 1 + f
  if (keep < 0) n = "0"
  else if (keep == 0) n = (substr(d, 1, 1) + 0 >= 5) ? "1" : "0"
  else {
    n = v_round(d, keep)
    if (v_e10 > e) n = n "0"
  }
  if (length(n) < f + 1) n = v_rep("0", f + 1 - length(n)) n
  s = substr(n, 1, length(n) - f)
  if (f > 0) s = s "." substr(n, length(n) - f + 1)
  return (neg ? "-" : "") s
}

# Number.prototype.toExponential core: finite x; f < 0 means "as many
# digits as necessary", else 0 <= f <= 100.
function num_exp(x, f,   neg, d, e) {
  neg = x < 0
  if (neg) x = -x
  if (x == 0) {
    if (f < 0) f = 0
    d = v_rep("0", f + 1)
    e = 0
  } else if (f < 0) {
    d = v_shortest(x)
    e = v_e10
  } else {
    d = v_round(v_exact(x), f + 1)
    e = v_e10
  }
  return (neg ? "-" : "") substr(d, 1, 1) (length(d) > 1 ? "." substr(d, 2) : "") "e" (e < 0 ? "-" : "+") (e < 0 ? -e : e)
}

# Number.prototype.toPrecision core: finite x, 1 <= p <= 100.
function num_prec(x, p,   neg, d, e) {
  neg = x < 0
  if (neg) x = -x
  if (x == 0) {
    d = v_rep("0", p)
    e = 0
  } else {
    d = v_round(v_exact(x), p)
    e = v_e10
  }
  if (e < -6 || e >= p)
    d = substr(d, 1, 1) (p > 1 ? "." substr(d, 2) : "") "e" (e < 0 ? "-" : "+") (e < 0 ? -e : e)
  else if (e == p - 1) d = d
  else if (e >= 0) d = substr(d, 1, e + 1) "." substr(d, e + 2)
  else d = "0." v_rep("0", -(e + 1)) d
  return (neg ? "-" : "") d
}

# Spacing between x > 0 and the next double.
function v_ulp(x,   e, p) {
  if (x < 2.2250738585072014e-308) return v_p2(-1074)
  e = int(log(x) / 0.6931471805599453)
  p = v_p2(e)
  while (p > x) { e--; p = v_p2(e) }
  while (v_p2(e + 1) <= x) e++
  return v_p2(e - 52)
}

# Exact decimal string of integer-valued x >= 0 divided by small r:
# returns quotient string, sets v_rem.
function v_divdec(s, r,   i, n, cur, q, c) {
  n = length(s); q = ""; v_rem = 0
  for (i = 1; i <= n; i++) {
    cur = v_rem * 10 + substr(s, i, 1)
    c = int(cur / r)
    v_rem = cur - c * r
    q = q c
  }
  sub(/^0+/, "", q)
  return q
}

# Number.prototype.toString(radix) for finite x and 2 <= radix <= 36, radix != 10.
function num_radix(x, radix,   neg, ip, fr, delta, digs, out, dg, buf, nb, c, s, i, carry) {
  if (x != x) return "NaN"
  if (x > 1.7976931348623157e308) return "Infinity"
  if (x < -1.7976931348623157e308) return "-Infinity"
  if (x == 0) return sprintf("%g", x) ~ /nan/ ? "NaN" : "0"
  digs = "0123456789abcdefghijklmnopqrstuvwxyz"
  neg = x < 0
  if (neg) x = -x
  ip = int(x)
  fr = x - ip
  delta = 0.5 * v_ulp(x)
  if (delta < v_p2(-1074)) delta = v_p2(-1074)
  buf = ""
  if (fr >= delta) {
    nb = 0
    do {
      fr = fr * radix
      delta = delta * radix
      dg = int(fr)
      nb++
      buf = buf substr(digs, dg + 1, 1)
      fr = fr - dg
      if (fr > 0.5 || (fr == 0.5 && dg % 2 == 1)) {
        if (fr + delta > 1) {
          while (1) {
            if (nb == 0) { ip += 1; break }
            c = index(digs, substr(buf, nb, 1)) - 1
            buf = substr(buf, 1, nb - 1)
            nb--
            if (c + 1 < radix) {
              buf = buf substr(digs, c + 2, 1)
              nb++
              break
            }
          }
          break
        }
      }
    } while (fr >= delta)
  }
  out = ""
  if (ip < 9007199254740992) {
    do {
      dg = ip % radix
      out = substr(digs, dg + 1, 1) out
      ip = (ip - dg) / radix
    } while (ip > 0)
  } else {
    s = sprintf("%.0f", ip)
    while (s != "") {
      s = v_divdec(s, radix)
      out = substr(digs, v_rem + 1, 1) out
    }
  }
  return (neg ? "-" : "") out (buf != "" ? "." buf : "")
}

# Digit character value in radix <= 36, or -1.
function v_digval(c,   i) {
  i = index("0123456789abcdefghijklmnopqrstuvwxyz", tolower(c))
  return i - 1
}

# Correctly rounded (ties-to-even) value of a binary digit string.
function v_bits2num(b,   n, m, i, x, rnd, sticky, last) {
  sub(/^0+/, "", b)
  n = length(b)
  if (n == 0) return 0
  m = (n < 53) ? n : 53
  x = 0
  for (i = 1; i <= m; i++) x = x * 2 + substr(b, i, 1)
  if (n <= 53) return x
  rnd = substr(b, 54, 1) + 0
  sticky = (index(substr(b, 55), "1") > 0)
  last = x % 2
  if (rnd && (sticky || last)) x++
  return x * v_p2(n - 53)
}

# Value of a digit string in radix (digits already validated).  Exact
# (correctly rounded) for radix 10 and powers of two; others accumulate.
function num_radixval(ds, radix,   n, i, k, b, v, j, x) {
  if (radix == 10) return ds + 0
  k = 0
  if (radix == 2) k = 1; else if (radix == 4) k = 2; else if (radix == 8) k = 3
  else if (radix == 16) k = 4; else if (radix == 32) k = 5
  n = length(ds)
  if (k > 0) {
    b = ""
    for (i = 1; i <= n; i++) {
      v = v_digval(substr(ds, i, 1))
      for (j = k - 1; j >= 0; j--) b = b (int(v / (2 ^ j)) % 2)
    }
    return v_bits2num(b)
  }
  x = 0
  for (i = 1; i <= n; i++) x = x * radix + v_digval(substr(ds, i, 1))
  return x
}

# Length of the longest prefix of raw that is a StrDecimalLiteral
# (including sign and Infinity); 0 if none.  For parseFloat.
function num_decprefix(raw,   s, sl) {
  sl = 0
  s = raw
  if (match(s, /^[+-]/)) sl = 1
  if (substr(s, sl + 1, 8) == "Infinity") return sl + 8
  if (match(substr(s, sl + 1), /^([0-9]+\.?[0-9]*|\.[0-9]+)([eE][+-]?[0-9]+)?/)) return sl + RLENGTH
  return 0
}
# BigInt: sign + little-endian base 2^24 limbs (1-based), interned by value.
#
# Storage (also used for negative scratch ids):
#   BigS[id] -1/0/1, BigN[id] limb count, BigL[id,i] limbs, BigIntern[key] id.
# Because values are interned, two BigInt ids are the same value iff equal ids.
#
# Public API:
#   big_init()                     install BigInt statics/prototype methods
#   big_call(name,self,argc,base,construct)
#   big_parse(raw)                 StringToBigInt (trim, sign, 0x/0o/0b) -> id or 0
#   big_literal(raw)               numeric literal body (underscores/trailing n ok)
#   big_text(id)                   decimal; big_radix(id,radix)
#   big_binary(op,a,b), big_unary(op,a)  operators; a or b is a BigInt
#   big_iszero(id), big_tonumber(id) -> JS number id, big_tobigint(v) -> id (EX on failure)
#   big_fromnumber(x) -> id of integral JS number id
#   big_tohex64(id) 16 hex digits of low 64 bits (two's complement)
#   big_fromhex64(hex,signed) -> id

function big_init(  c, p) {
	c = I[R, "BigInt"]
	p = I[R, "BigInt.prototype"]
	method(c, "asIntN", "BigInt.asIntN", 2)
	method(c, "asUintN", "BigInt.asUintN", 2)
	method(p, "toLocaleString", "BigInt.prototype.toLocaleString", 0)
	method(p, "toString", "BigInt.prototype.toString", 0)
	method(p, "valueOf", "BigInt.prototype.valueOf", 0)
	define(p, tokey(W["toStringTag"]), str("BigInt"), "c")
}

function big_call(name, self, argc, base, construct,  v, p, d, r, a, b, n, id) {
	if (name == "BigInt") {
		if (construct) return fail("TypeError", "BigInt is not a constructor")
		v = arg(base, argc, 1)
		p = primitive(v, "number")
		if (EX) return U
		if (T[p] == "number") return big_fromnumber(p)
		return big_tobigint(p)
	}
	if (name == "BigInt.asIntN" || name == "BigInt.asUintN") {
		n = big_toindex(arg(base, argc, 1))
		if (EX) return U
		id = big_tobigint(arg(base, argc, 2))
		if (EX) return U
		BigTmp = 0
		d = big_tmp()
		if (!big_asn(id, n, name == "BigInt.asIntN", d)) return fail("RangeError", "Maximum BigInt size exceeded")
		return big_make(d)
	}
	if (name == "BigInt.prototype.valueOf") return big_thisvalue(self)
	if (name == "BigInt.prototype.toString" || name == "BigInt.prototype.toLocaleString") {
		id = big_thisvalue(self)
		if (EX) return U
		r = 10
		if (name == "BigInt.prototype.toString") {
			a = arg(base, argc, 1)
			if (a != U) {
				r = big_tointeger(a)
				if (EX) return U
				if (r < 2 || r > 36) return fail("RangeError", "toString() radix must be between 2 and 36")
			}
		}
		return str(big_radix(id, r))
	}
	return 0
}

# ---------------------------------------------------------------- conversion helpers

function big_thisvalue(self) {
	if (T[self] == "bigint") return self
	if (isobj(self) && Kind[self] == "BigInt" && T[Box[self]] == "bigint") return Box[self]
	return fail("TypeError", "not a BigInt")
}

# ToIntegerOrInfinity on a JS value id (user code may run); returns AWK number, +-1e300 for infinities
function big_tointeger(v,  n, d) {
	n = tonum(v)
	if (EX) return 0
	if (n == NAN) return 0
	if (n == PINF) return 1e300
	if (n == NINF) return -1e300
	d = N[n]
	return d < 0 ? -int(-d) : int(d)
}

function big_toindex(v,  d) {
	d = big_tointeger(v)
	if (EX) return 0
	if (d < 0 || d > 9007199254740991) {
		fail("RangeError", "Invalid value: not (convertible to) a safe integer")
		return 0
	}
	return d
}

# ToBigInt(value) -> id or U with EX set
function big_tobigint(v,  p, id) {
	p = primitive(v, "number")
	if (EX) return U
	if (T[p] == "bigint") return p
	if (T[p] == "boolean") return big_small(p == TRUE ? 1 : 0)
	if (T[p] == "string") {
		id = big_parse(text(p))
		if (!id) return fail("SyntaxError", "Cannot convert " text(p) " to a BigInt")
		return id
	}
	return fail("TypeError", "Cannot convert " text(tostr(p)) " to a BigInt")
}

function big_fromnumber(x,  d, z) {
	if (x == NAN || x == PINF || x == NINF) return fail("RangeError", "The number " text(tostr(x)) " cannot be converted to a BigInt because it is not an integer")
	d = N[x]
	if (d != big_floor(d)) return fail("RangeError", "The number " text(tostr(x)) " cannot be converted to a BigInt because it is not an integer")
	BigTmp = 0
	z = big_tmp()
	big_fromdbl(d, z)
	return big_make(z)
}

function big_floor(d,  t) {
	if (d >= 9007199254740992 || d <= -9007199254740992) return d
	t = int(d)
	if (t > d) t--
	return t
}

# integral double -> scratch/permanent slot z
function big_fromdbl(d, z,  n, s, m) {
	s = 1
	if (d < 0) { s = -1; d = -d }
	n = 0
	while (d > 0) {
		m = d % 16777216
		BigL[z, ++n] = m
		d = (d - m) / 16777216
	}
	BigN[z] = n
	BigS[z] = n ? s : 0
}

function big_small(k,  z) {
	BigTmp = 0
	z = big_tmp()
	big_fromdbl(k, z)
	return big_make(z)
}

function big_iszero(id) { return BigN[id] == 0 }

# nearest double (ties to even) -> JS number id
function big_tonumber(id,  n, bl, v, i, sh, z, lost, m, p, e, b, s, z2) {
	n = BigN[id]
	if (n == 0) return num(0)
	s = BigS[id]
	bl = big_bitlen(id)
	if (bl <= 53) {
		v = 0
		for (i = n; i >= 1; i--) v = v * 16777216 + BigL[id, i]
		return num(s * v)
	}
	sh = bl - 54
	BigTmp = 0
	z = big_tmp()
	lost = big_shr(id, sh, z)
	# z has 54 bits: its low bit is the round bit and the rest are 53 mantissa bits.
	b = BigL[z, 1] % 2
	z2 = big_tmp()
	big_shr(z, 1, z2)
	m = 0
	for (i = BigN[z2]; i >= 1; i--) m = m * 16777216 + BigL[z2, i]
	e = sh + 1
	if (b && (lost || m % 2 == 1)) m++
	if (e > 971 || (e == 971 && m >= 9007199254740992)) return s < 0 ? NINF : PINF
	p = 1
	i = 2
	while (e > 0) {
		if (e % 2) p *= i
		e = (e - e % 2) / 2
		if (e > 0) i *= i
	}
	return num(s * m * p)
}

# ---------------------------------------------------------------- scratch + interning

function big_tmp() { return --BigTmp }

function big_copy(x, z,  i, n) {
	n = BigN[x]
	for (i = 1; i <= n; i++) BigL[z, i] = BigL[x, i]
	BigN[z] = n
	BigS[z] = BigS[x]
}

function big_trim(z,  n) {
	n = BigN[z]
	while (n > 0 && BigL[z, n] == 0) n--
	BigN[z] = n
	if (n == 0) BigS[z] = 0
}

function big_setsign(z, s) { BigS[z] = BigN[z] ? s : 0 }

function big_make(z,  n, i, key, id) {
	big_trim(z)
	n = BigN[z]
	key = BigS[z]
	for (i = 1; i <= n; i++) key = key "," BigL[z, i]
	if (key in BigIntern) return BigIntern[key]
	id = alloc("bigint")
	for (i = 1; i <= n; i++) BigL[id, i] = BigL[z, i]
	BigN[id] = n
	BigS[id] = BigS[z]
	BigIntern[key] = id
	return id
}

# ---------------------------------------------------------------- magnitude arithmetic

function big_cmpmag(x, y,  nx, ny, i) {
	nx = BigN[x]; ny = BigN[y]
	if (nx != ny) return nx < ny ? -1 : 1
	for (i = nx; i >= 1; i--)
		if (BigL[x, i] != BigL[y, i]) return BigL[x, i] < BigL[y, i] ? -1 : 1
	return 0
}

function big_cmp(x, y,  sx, sy, c) {
	sx = BigS[x]; sy = BigS[y]
	if (sx != sy) return sx < sy ? -1 : 1
	if (sx == 0) return 0
	c = big_cmpmag(x, y)
	return sx < 0 ? -c : c
}

function big_addmag(x, y, z,  nx, ny, n, i, t, c) {
	nx = BigN[x]; ny = BigN[y]
	n = nx > ny ? nx : ny
	c = 0
	for (i = 1; i <= n; i++) {
		t = (i <= nx ? BigL[x, i] : 0) + (i <= ny ? BigL[y, i] : 0) + c
		if (t >= 16777216) { t -= 16777216; c = 1 } else c = 0
		BigL[z, i] = t
	}
	if (c) BigL[z, ++n] = 1
	BigN[z] = n
}

# |x| - |y|, requires |x| >= |y|
function big_submag(x, y, z,  nx, ny, i, t, c) {
	nx = BigN[x]; ny = BigN[y]
	c = 0
	for (i = 1; i <= nx; i++) {
		t = BigL[x, i] - (i <= ny ? BigL[y, i] : 0) - c
		if (t < 0) { t += 16777216; c = 1 } else c = 0
		BigL[z, i] = t
	}
	BigN[z] = nx
	big_trim(z)
}

# z = x + sy*y style signed add; sy is the effective sign multiplier of y
function big_add(x, y, sy, z,  sx, ey, c) {
	sx = BigS[x]
	ey = BigS[y] * sy
	if (sx == 0) sx = ey
	if (ey == 0) ey = sx
	if (sx == ey) {
		big_addmag(x, y, z)
		big_setsign(z, sx)
		return
	}
	c = big_cmpmag(x, y)
	if (c == 0) { BigN[z] = 0; BigS[z] = 0; return }
	if (c > 0) { big_submag(x, y, z); big_setsign(z, sx) }
	else { big_submag(y, x, z); big_setsign(z, ey) }
}

# z distinct from x,y
function big_mul(x, y, z,  nx, ny, i, j, xi, t, c) {
	nx = BigN[x]; ny = BigN[y]
	if (nx == 0 || ny == 0) { BigN[z] = 0; BigS[z] = 0; return }
	for (i = 1; i <= nx + ny; i++) BigL[z, i] = 0
	for (i = 1; i <= nx; i++) {
		xi = BigL[x, i]
		c = 0
		for (j = 1; j <= ny; j++) {
			t = BigL[z, i + j - 1] + xi * BigL[y, j] + c
			c = int(t / 16777216)
			BigL[z, i + j - 1] = t - c * 16777216
		}
		BigL[z, i + ny] = c
	}
	BigN[z] = nx + ny
	big_trim(z)
	big_setsign(z, BigS[x] * BigS[y])
}

# z = |x| / k (k < 2^29), returns remainder; z may alias x
function big_divsmall(x, k, z,  n, i, t, q, r) {
	n = BigN[x]
	r = 0
	for (i = n; i >= 1; i--) {
		t = r * 16777216 + BigL[x, i]
		q = int(t / k)
		r = t - q * k
		BigL[z, i] = q
	}
	BigN[z] = n
	big_trim(z)
	return r
}

# z = |x| * k + a (k, a < 2^29); z may alias x
function big_muladd(x, k, a, z,  n, i, t, c) {
	n = BigN[x]
	c = a
	for (i = 1; i <= n; i++) {
		t = BigL[x, i] * k + c
		c = int(t / 16777216)
		BigL[z, i] = t - c * 16777216
	}
	while (c > 0) {
		t = c % 16777216
		BigL[z, ++n] = t
		c = (c - t) / 16777216
	}
	BigN[z] = n
}

# magnitude division: q = |x| / |y|, r = |x| % |y|; q,r scratch distinct from x,y; y nonzero
function big_divmag(x, y, q, r,  nx, n, m, u, v, d, i, j, k, qh, rh, nm, bw, cr, p, t, vt, v2) {
	nx = BigN[x]
	n = BigN[y]
	if (big_cmpmag(x, y) < 0) {
		for (i = 1; i <= nx; i++) BigL[r, i] = BigL[x, i]
		BigN[r] = nx
		BigN[q] = 0
		return
	}
	if (n == 1) {
		t = big_divsmall(x, BigL[y, 1], q)
		BigN[r] = 0
		if (t > 0) { BigL[r, 1] = t; BigN[r] = 1 }
		return
	}
	u = big_tmp()
	v = big_tmp()
	d = int(16777216 / (BigL[y, n] + 1))
	big_muladd(x, d, 0, u)
	if (BigN[u] == nx) BigL[u, ++BigN[u]] = 0
	big_muladd(y, d, 0, v)
	m = nx - n
	vt = BigL[v, n]
	v2 = BigL[v, n - 1]
	for (j = m; j >= 0; j--) {
		nm = BigL[u, j + n + 1] * 16777216 + BigL[u, j + n]
		qh = int(nm / vt)
		rh = nm - qh * vt
		while (qh >= 16777216 || qh * v2 > rh * 16777216 + BigL[u, j + n - 1]) {
			qh--
			rh += vt
			if (rh >= 16777216) break
		}
		bw = 0
		cr = 0
		for (i = 1; i <= n; i++) {
			p = qh * BigL[v, i] + cr
			cr = int(p / 16777216)
			t = BigL[u, i + j] - (p - cr * 16777216) - bw
			if (t < 0) { t += 16777216; bw = 1 } else bw = 0
			BigL[u, i + j] = t
		}
		t = BigL[u, j + n + 1] - cr - bw
		if (t < 0) {
			t += 16777216
			qh--
			cr = 0
			for (i = 1; i <= n; i++) {
				p = BigL[u, i + j] + BigL[v, i] + cr
				if (p >= 16777216) { p -= 16777216; cr = 1 } else cr = 0
				BigL[u, i + j] = p
			}
			t += cr
			if (t >= 16777216) t -= 16777216
		}
		BigL[u, j + n + 1] = t
		BigL[q, j + 1] = qh
	}
	BigN[q] = m + 1
	big_trim(q)
	for (i = 1; i <= n; i++) BigL[r, i] = BigL[u, i]
	BigN[r] = n
	big_divsmall(r, d, r)
}

function big_bitlen(x,  n, top, b) {
	n = BigN[x]
	if (n == 0) return 0
	top = BigL[x, n]
	b = 0
	while (top > 0) { top = int(top / 2); b++ }
	return (n - 1) * 24 + b
}

function big_pow2(k,  p, b) {
	p = 1
	b = 2
	while (k > 0) {
		if (k % 2) p *= b
		k = (k - k % 2) / 2
		if (k > 0) b *= b
	}
	return p
}

# z = |x| << nb (nb < 2^30), z distinct from x
function big_shl(x, nb, z,  ls, mul, n, i, t, c) {
	ls = int(nb / 24)
	mul = big_pow2(nb - ls * 24)
	n = BigN[x]
	for (i = 1; i <= ls; i++) BigL[z, i] = 0
	c = 0
	for (i = 1; i <= n; i++) {
		t = BigL[x, i] * mul + c
		c = int(t / 16777216)
		BigL[z, ls + i] = t - c * 16777216
	}
	n += ls
	if (c > 0) BigL[z, ++n] = c
	BigN[z] = n
	BigS[z] = BigS[x]
}

# z = |x| >> nb; returns 1 if any nonzero bit was discarded; z distinct from x
function big_shr(x, nb, z,  ls, dv, n, i, t, lost, m) {
	ls = int(nb / 24)
	dv = big_pow2(nb - ls * 24)
	n = BigN[x]
	lost = 0
	for (i = 1; i <= ls && i <= n; i++) if (BigL[x, i] != 0) lost = 1
	if (ls >= n) {
		BigN[z] = 0; BigS[z] = 0
		return n > 0
	}
	if (BigL[x, ls + 1] % dv != 0) lost = 1
	m = n - ls
	for (i = 1; i <= m; i++) {
		t = (i + ls + 1 <= n ? BigL[x, i + ls + 1] : 0) * 16777216 + BigL[x, i + ls]
		t = int(t / dv)
		BigL[z, i] = t % 16777216
	}
	BigN[z] = m
	BigS[z] = BigS[x]
	big_trim(z)
	return lost
}

# ---------------------------------------------------------------- bitwise (two's complement)

function big_nib(op, a, b,  r, k, i, x, y, bit) {
	if (!(op in BigNibInit)) {
		BigNibInit[op] = 1
		for (x = 0; x < 16; x++) for (y = 0; y < 16; y++) {
			r = 0
			for (i = 0; i < 4; i++) {
				k = (int(x / big_pow2(i)) % 2)
				bit = (int(y / big_pow2(i)) % 2)
				if (op == "&") k = (k && bit) ? 1 : 0
				else if (op == "|") k = (k || bit) ? 1 : 0
				else k = (k != bit) ? 1 : 0
				r += k * big_pow2(i)
			}
			BigNib[op, x, y] = r
		}
	}
	return BigNib[op, a, b]
}

function big_bit24(op, a, b,  r, i, m, na, nb) {
	r = 0
	m = 1
	for (i = 0; i < 6; i++) {
		na = a % 16; nb = b % 16
		r += big_nib(op, na, nb) * m
		a = (a - na) / 16
		b = (b - nb) / 16
		m *= 16
	}
	return r
}

# limbs of two's complement of x into t (len L); x may be negative
function big_tc(x, L, t,  i, n, bw, v, neg) {
	n = BigN[x]
	neg = BigS[x] < 0
	bw = neg ? 1 : 0
	for (i = 1; i <= L; i++) {
		v = i <= n ? BigL[x, i] : 0
		if (neg) {
			v = v - bw
			if (v < 0) { v += 16777216; bw = 1 } else bw = 0
			v = 16777215 - v
		}
		BigL[t, i] = v
	}
}

function big_bitop(op, x, y, z,  L, tx, ty, i, neg, bw, v) {
	L = (BigN[x] > BigN[y] ? BigN[x] : BigN[y]) + 1
	tx = big_tmp(); ty = big_tmp()
	big_tc(x, L, tx)
	big_tc(y, L, ty)
	for (i = 1; i <= L; i++) BigL[z, i] = big_bit24(op, BigL[tx, i], BigL[ty, i])
	neg = BigL[z, L] == 16777215
	if (neg) {
		bw = 1
		for (i = 1; i <= L; i++) {
			v = 16777215 - BigL[z, i] + bw
			if (v >= 16777216) { v -= 16777216; bw = 1 } else bw = 0
			BigL[z, i] = v
		}
	}
	BigN[z] = L
	big_trim(z)
	big_setsign(z, neg ? -1 : 1)
}

# z = asIntN/asUintN(bits, x); returns 0 when too large
function big_asn(x, bits, signed, z,  bl, m, t, i, k, rem, c) {
	if (bits == 0) { BigN[z] = 0; BigS[z] = 0; return 1 }
	bl = big_bitlen(x)
	if (BigS[x] >= 0 && bl <= bits - (signed ? 1 : 0)) { big_copy(x, z); return 1 }
	if (signed && BigS[x] < 0 && bl < bits) { big_copy(x, z); return 1 }
	if (bits > 1073741824) return 0
	# m = x mod 2^bits, via two's complement of enough limbs
	k = int((bits + 23) / 24)
	t = big_tmp()
	big_tc(x, k + (BigN[x] > k ? BigN[x] - k : 0) + 1, t)
	rem = bits - (k - 1) * 24
	for (i = 1; i < k; i++) BigL[z, i] = BigL[t, i]
	BigL[z, k] = BigL[t, k] % big_pow2(rem)
	BigN[z] = k
	BigS[z] = 1
	big_trim(z)
	if (signed && bits > 0) {
		# if bit (bits-1) set, subtract 2^bits
		c = int(BigL[z, k] / big_pow2(rem - 1)) % 2
		if (BigN[z] == k && c) {
			for (i = 1; i <= k; i++) BigL[z, i] = BigL[z, i]
			t = big_tmp()
			BigN[t] = k
			for (i = 1; i < k; i++) BigL[t, i] = 0
			BigL[t, k] = big_pow2(rem)
			BigS[t] = 1
			big_trim(t)
			m = big_tmp()
			big_add(z, t, -1, m)
			big_copy(m, z)
		}
	}
	return 1
}

# ---------------------------------------------------------------- string conversion

function big_radix(id, radix,  n, k, chunk, z, s, out, d, r, i, digs, j) {
	n = BigN[id]
	if (n == 0) return "0"
	digs = "0123456789abcdefghijklmnopqrstuvwxyz"
	chunk = 1
	k = 0
	while (chunk * radix < 536870912) { chunk *= radix; k++ }
	BigTmp = 0
	z = big_tmp()
	big_copy(id, z)
	out = ""
	while (BigN[z] > 0) {
		r = big_divsmall(z, chunk, z)
		for (j = 0; j < k; j++) {
			d = r % radix
			r = (r - d) / radix
			out = substr(digs, d + 1, 1) out
			if (BigN[z] == 0 && r == 0) break
		}
	}
	sub(/^0+/, "", out)
	return (BigS[id] < 0 ? "-" : "") out
}

function big_text(id) { return big_radix(id, 10) }

# digits (already validated, lowercase) in radix -> id
function big_fromdigits(s, radix, neg,  chunk, k, z, i, n, part, v, digs, j) {
	digs = "0123456789abcdefghijklmnopqrstuvwxyz"
	chunk = 1
	k = 0
	while (chunk * radix < 33554432) { chunk *= radix; k++ }
	BigTmp = 0
	z = big_tmp()
	BigN[z] = 0
	BigS[z] = 0
	n = length(s)
	i = 1
	while (i <= n) {
		part = substr(s, i, k)
		v = 0
		for (j = 1; j <= length(part); j++) v = v * radix + index(digs, substr(part, j, 1)) - 1
		big_muladd(z, length(part) == k ? chunk : big_ipow(radix, length(part)), v, z)
		i += k
	}
	big_trim(z)
	big_setsign(z, neg ? -1 : 1)
	return big_make(z)
}

function big_ipow(b, e,  r) {
	r = 1
	while (e-- > 0) r *= b
	return r
}

function big_wslen(s, i,  c, c2, c3) {
	c = substr(s, i, 1)
	if (c == " " || c == "\t" || c == "\n" || c == "\v" || c == "\f" || c == "\r") return 1
	c2 = substr(s, i, 2)
	if (c2 == "\302\240") return 2
	c3 = substr(s, i, 3)
	if (c3 == "\357\273\277" || c3 == "\341\232\200" || c3 == "\342\200\257" || c3 == "\342\201\237" || c3 == "\343\200\200" || c3 == "\342\200\250" || c3 == "\342\200\251") return 3
	if (substr(c3, 1, 2) == "\342\200" && substr(c3, 3, 1) >= "\200" && substr(c3, 3, 1) <= "\212") return 3
	return 0
}

function big_trimws(s,  i, n, k, j) {
	n = length(s)
	i = 1
	while (i <= n && (k = big_wslen(s, i)) > 0) i += k
	s = substr(s, i)
	# trailing: try each ws width ending at end
	while (length(s) > 0) {
		if (big_wslen(s, length(s)) == 1) s = substr(s, 1, length(s) - 1)
		else if (length(s) >= 2 && big_wslen(s, length(s) - 1) == 2) s = substr(s, 1, length(s) - 2)
		else if (length(s) >= 3 && big_wslen(s, length(s) - 2) == 3) s = substr(s, 1, length(s) - 3)
		else break
	}
	return s
}

# StringToBigInt on raw UTF-8 text -> id or 0
function big_parse(raw,  s, p, neg) {
	s = big_trimws(raw)
	if (s == "") return big_small(0)
	p = tolower(substr(s, 1, 2))
	if (p == "0x" && substr(s, 3) ~ /^[0-9a-fA-F]+$/) return big_fromdigits(tolower(substr(s, 3)), 16, 0)
	if (p == "0o" && substr(s, 3) ~ /^[0-7]+$/) return big_fromdigits(substr(s, 3), 8, 0)
	if (p == "0b" && substr(s, 3) ~ /^[01]+$/) return big_fromdigits(substr(s, 3), 2, 0)
	neg = 0
	if (substr(s, 1, 1) == "-") { neg = 1; s = substr(s, 2) }
	else if (substr(s, 1, 1) == "+") s = substr(s, 2)
	if (s !~ /^[0-9]+$/) return 0
	return big_fromdigits(s, 10, neg)
}

# BigInt numeric literal text: separators and trailing n allowed, no sign
function big_literal(raw,  s) {
	s = raw
	gsub(/_/, "", s)
	if (substr(s, length(s), 1) == "n") s = substr(s, 1, length(s) - 1)
	if (s == "" || substr(s, 1, 1) == "-" || substr(s, 1, 1) == "+") return 0
	return big_parse(s)
}

# ---------------------------------------------------------------- 64-bit helpers for typed arrays

function big_tohex64(id,  z, i, j, out, v, d, k) {
	BigTmp = 0
	z = big_tmp()
	big_asn(id, 64, 0, z)
	out = ""
	for (i = 1; i <= 3; i++) {
		v = i <= BigN[z] ? BigL[z, i] : 0
		for (j = 0; j < 6; j++) {
			d = v % 16
			v = (v - d) / 16
			k = k substr("0123456789abcdef", d + 1, 1)
		}
	}
	for (i = 16; i >= 1; i--) out = out substr(k, i, 1)
	return out
}

function big_fromhex64(digits, signed,  id, t, z, k) {
	id = big_fromdigits(tolower(digits), 16, 0)
	if (!signed) return id
	BigTmp = 0
	z = big_tmp()
	big_asn(id, 64, 1, z)
	return big_make(z)
}

# ---------------------------------------------------------------- operators

# returns 2 when unordered, else -1/0/1 for BigInt x vs number double d (finite)
function big_cmpdbl(x, d,  fl, z, c) {
	fl = big_floor(d)
	BigTmp = 0
	z = big_tmp()
	big_fromdbl(fl, z)
	c = big_cmp(x, z)
	if (c == 0 && d > fl) return -1
	return c
}

# compare BigInt id a with other primitive id b; returns -1/0/1 or 2 (undefined); flag: loose equality semantics
function big_cmpmixed(a, b, loose,  d, id, t) {
	t = T[b]
	if (t == "bigint") return big_cmp(a, b)
	if (t == "string") {
		id = big_parse(text(b))
		if (!id) return 2
		return big_cmp(a, id)
	}
	if (t == "boolean") return big_cmpdbl(a, b == TRUE ? 1 : 0)
	if (t == "number") {
		if (b == NAN) return 2
		if (b == PINF) return -1
		if (b == NINF) return 1
		return big_cmpdbl(a, N[b])
	}
	if (loose) return 2
	if (t == "null") return big_cmpdbl(a, 0)
	if (t == "symbol") {
		fail("TypeError", "Cannot convert a Symbol value to a number")
		return 2
	}
	return 2
}

function big_prim(v, hint) {
	if (T[v] == "object" || T[v] == "function") return primitive(v, hint)
	return v
}

function big_binary(op, a, b,  x, y, c, z, r, s, n, sa, sb, rq, rr, e, bl) {
	if (op == "===" || op == "!==") {
		r = (a == b)
		return bool(op == "===" ? r : !r)
	}
	if (op == "==" || op == "!=") {
		a = big_prim(a, "default")
		if (EX) return U
		b = big_prim(b, "default")
		if (EX) return U
		if (T[a] == "bigint") c = big_cmpmixed(a, b, 1)
		else {
			c = big_cmpmixed(b, a, 1)
			if (c != 2) c = -c
		}
		return bool(op == "==" ? c == 0 : c != 0)
	}
	if (op == "<" || op == ">" || op == "<=" || op == ">=") {
		a = big_prim(a, "number")
		if (EX) return U
		b = big_prim(b, "number")
		if (EX) return U
		if (T[a] == "bigint") c = big_cmpmixed(a, b, 0)
		else {
			c = big_cmpmixed(b, a, 0)
			if (c != 2) c = -c
		}
		if (EX) return U
		if (c == 2) return FALSE
		if (op == "<") return bool(c < 0)
		if (op == ">") return bool(c > 0)
		if (op == "<=") return bool(c <= 0)
		return bool(c >= 0)
	}
	if (op == "+") {
		a = big_prim(a, "default")
		if (EX) return U
		b = big_prim(b, "default")
		if (EX) return U
		if (T[a] == "string" || T[b] == "string") {
			x = tostr(a)
			if (EX) return U
			y = tostr(b)
			if (EX) return U
			return str16(str_hex(x) str_hex(y))
		}
	} else {
		a = big_prim(a, "number")
		if (EX) return U
		b = big_prim(b, "number")
		if (EX) return U
	}
	if (T[a] != "bigint" || T[b] != "bigint") return fail("TypeError", "Cannot mix BigInt and other types, use explicit conversions")
	BigTmp = 0
	z = big_tmp()
	if (op == "+") big_add(a, b, 1, z)
	else if (op == "-") big_add(a, b, -1, z)
	else if (op == "*") big_mul(a, b, z)
	else if (op == "/" || op == "%") {
		if (BigN[b] == 0) return fail("RangeError", "Division by zero")
		rq = big_tmp(); rr = big_tmp()
		big_divmag(a, b, rq, rr)
		if (op == "/") {
			big_copy(rq, z)
			big_setsign(z, BigS[a] * BigS[b])
		} else {
			big_copy(rr, z)
			big_setsign(z, BigS[a])
		}
	}
	else if (op == "**") {
		if (BigS[b] < 0) return fail("RangeError", "Exponent must be non-negative")
		if (!big_pow(a, b, z)) return fail("RangeError", "Maximum BigInt size exceeded")
	}
	else if (op == "<<" || op == ">>") {
		n = big_shiftcount(b)
		if (op == ">>") n = -n
		if (!big_shift(a, n, z)) return fail("RangeError", "Maximum BigInt size exceeded")
	}
	else if (op == ">>>") return fail("TypeError", "BigInts have no unsigned right shift, use >> instead")
	else if (op == "&" || op == "|" || op == "^") big_bitop(op, a, b, z)
	else return unsupported("BigInt operator " op)
	return big_make(z)
}

# shift count as AWK number (sign preserved); huge magnitudes become +-1e18
function big_shiftcount(b,  n, v, i) {
	n = BigN[b]
	if (n > 2) return BigS[b] * 1e18
	v = 0
	for (i = n; i >= 1; i--) v = v * 16777216 + BigL[b, i]
	return BigS[b] * v
}

# z = x << n (n negative: arithmetic right shift); returns 0 if too large
function big_shift(x, n, z,  t, lost) {
	if (BigN[x] == 0) { BigN[z] = 0; BigS[z] = 0; return 1 }
	if (n == 0) { big_copy(x, z); return 1 }
	if (n > 0) {
		if (n + big_bitlen(x) > 1073741824) return 0
		big_shl(x, n, z)
		return 1
	}
	n = -n
	if (n > big_bitlen(x)) {
		if (BigS[x] < 0) { BigL[z, 1] = 1; BigN[z] = 1; BigS[z] = -1 }
		else { BigN[z] = 0; BigS[z] = 0 }
		return 1
	}
	lost = big_shr(x, n, z)
	if (BigS[x] < 0) {
		if (lost) {
			t = big_tmp()
			BigL[t, 1] = 1; BigN[t] = 1; BigS[t] = 1
			big_addmag(z, t, z)
		}
		BigS[z] = -1
		big_setsign(z, -1)
	}
	return 1
}

# z = x ** e (e >= 0); returns 0 when too large
function big_pow(x, e, z,  en, i, ev, r, b, t, bl, parity) {
	en = BigN[e]
	if (en == 0) { BigL[z, 1] = 1; BigN[z] = 1; BigS[z] = 1; return 1 }
	if (BigN[x] == 0) { BigN[z] = 0; BigS[z] = 0; return 1 }
	if (BigN[x] == 1 && BigL[x, 1] == 1) {
		parity = BigL[e, 1] % 2
		BigL[z, 1] = 1; BigN[z] = 1
		BigS[z] = (BigS[x] < 0 && parity) ? -1 : 1
		return 1
	}
	if (en > 2) return 0
	ev = 0
	for (i = en; i >= 1; i--) ev = ev * 16777216 + BigL[e, i]
	bl = big_bitlen(x)
	if ((bl - 1) * ev > 1073741824) return 0
	r = big_tmp(); b = big_tmp(); t = big_tmp()
	BigL[r, 1] = 1; BigN[r] = 1; BigS[r] = 1
	big_copy(x, b)
	while (ev > 0) {
		if (ev % 2) {
			big_mul(r, b, t)
			big_copy(t, r)
		}
		ev = (ev - ev % 2) / 2
		if (ev > 0) {
			big_mul(b, b, t)
			big_copy(t, b)
		}
	}
	big_copy(r, z)
	return 1
}

function big_unary(op, a,  z, one) {
	if (op == "!") return bool(BigN[a] == 0)
	if (op == "+") return fail("TypeError", "Cannot convert a BigInt value to a number")
	BigTmp = 0
	z = big_tmp()
	if (op == "-") {
		big_copy(a, z)
		BigS[z] = -BigS[a]
		return big_make(z)
	}
	if (op == "~") {
		# ~x = -x - 1
		one = big_tmp()
		BigL[one, 1] = 1; BigN[one] = 1; BigS[one] = 1
		big_add(a, one, 1, z)
		BigS[z] = -BigS[z]
		return big_make(z)
	}
	if (op == "++" || op == "--") {
		one = big_tmp()
		BigL[one, 1] = 1; BigN[one] = 1; BigS[one] = 1
		big_add(a, one, op == "++" ? 1 : -1, z)
		return big_make(z)
	}
	return unsupported("BigInt unary operator " op)
}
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
# lex.awk -- JavaScript tokenizer over raw UTF-8 source bytes (LC_ALL=C).
#
# State: LX_* (source, window, position), PS_* (current token).  The parser pulls
# one token at a time with lx_next(); '/', '/=' and '}' tokens are re-scanned by
# the parser as regexp literals / template continuations (lx_rescan_*) because only
# the parser knows the grammar context.  A window LX_w of the source starting at
# LX_pos always holds >= 512 bytes (or the rest of the source), so short tokens
# never need a bounds check; long ones call lx_grow().
#
# Token (PS_t): id num big str tpl re priv p eof
#   id    PS_v name (UTF-8), PS_esc=1 if written with \u escapes
#   num   PS_v digits text without separators (no sign), PS_k dec|hex|oct|bin|legacy|nod
#   big   PS_v like num (no trailing n)
#   str   PS_v UTF-16 hex, PS_oct=1 if it has a legacy octal / \8 \9 escape
#   tpl   PS_v cooked UTF-16 hex, PS_cok=0 if cooked is undefined, PS_raw raw UTF-16
#         hex, PS_tail=1 when the chunk ends the template (` rather than ${)
#   re    PS_v body (UTF-8 bytes), PS_f flags
#   priv  PS_v name without '#'
#   p     punctuator in PS_v
# Position: PS_s/PS_e byte offsets [s,e), PS_ln line, PS_nl = line terminator
# between the previous token and this one.

function lx_init(src, module,   i) {
    LX_src = src; LX_len = length(src); LX_pos = 1; LX_line = 1
    LX_mod = module
    LX_W = 2048; LX_buf = substr(src, 1, LX_W); LX_wo = 0
    PS_t = ""; PS_v = ""; PS_nl = 0; PS_ln = 1; PS_s = 1; PS_e = 1; PS_pe = 1; PS_pl = 1
    PS_esc = 0; PS_oct = 0
}
function lx_win() { return substr(LX_buf, LX_wo + 1) }
function lx_seek(pos, line) {
    LX_pos = pos; LX_line = line
    LX_W = 2048; LX_buf = substr(LX_src, pos, LX_W); LX_wo = 0
}
function lx_grow(   rem) {
    rem = length(LX_buf) - LX_wo
    if (LX_pos + rem > LX_len) return 0
    LX_W = (rem < LX_W ? LX_W : rem) * 4
    LX_buf = substr(LX_src, LX_pos, LX_W); LX_wo = 0
    return 1
}
function lx_adv(n,   rem) {
    LX_pos += n; LX_wo += n
    rem = length(LX_buf) - LX_wo
    if (rem < 512 && LX_pos + rem <= LX_len) {
        LX_W = 2048; LX_buf = substr(LX_src, LX_pos, LX_W); LX_wo = 0
    }
}

function lx_err(msg) {
    ps_error(msg, LX_line)
    PS_t = "eof"; PS_v = ""
}

# ---- state snapshots (arrow / pattern lookahead) ----
function lx_save(k) {
    LXS_pos[k] = PS_s; LXS_line[k] = PS_ln; LXS_nl[k] = PS_nl
    LXS_t[k] = PS_t; LXS_v[k] = PS_v; LXS_e[k] = PS_e; LXS_esc[k] = PS_esc
    LXS_oct[k] = PS_oct; LXS_k[k] = PS_k; LXS_f[k] = PS_f; LXS_cok[k] = PS_cok
    LXS_raw[k] = PS_raw; LXS_tail[k] = PS_tail; LXS_pe[k] = PS_pe; LXS_pl[k] = PS_pl
    LXS_lpos[k] = LX_pos; LXS_lline[k] = LX_line
}
function lx_restore(k) {
    PS_s = LXS_pos[k]; PS_ln = LXS_line[k]; PS_nl = LXS_nl[k]
    PS_t = LXS_t[k]; PS_v = LXS_v[k]; PS_e = LXS_e[k]; PS_esc = LXS_esc[k]
    PS_oct = LXS_oct[k]; PS_k = LXS_k[k]; PS_f = LXS_f[k]; PS_cok = LXS_cok[k]
    PS_raw = LXS_raw[k]; PS_tail = LXS_tail[k]; PS_pe = LXS_pe[k]; PS_pl = LXS_pl[k]
    if (LX_pos != LXS_lpos[k]) lx_seek(LXS_lpos[k], LXS_lline[k])
    LX_line = LXS_lline[k]
}

# ---- Unicode identifier classes (ranges fetched once from the host helper) ----
function lx_idload(kind,   r, n, i, a, p) {
    r = host_request("IDRANGES\t" kind)
    n = split(r, a, " ")
    for (i = 1; i <= n; i++) {
        split(a[i], p, "-")
        LX_lo[kind, i] = hexnum(p[1]); LX_hi[kind, i] = hexnum(p[2])
    }
    LX_n[kind] = n
}
function lx_idprop(kind, cp,   lo, hi, mid, key) {
    key = kind SUBSEP cp
    if (key in LX_idc) return LX_idc[key]
    if (!(kind in LX_n)) lx_idload(kind)
    lo = 1; hi = LX_n[kind]
    while (lo <= hi) {
        mid = int((lo + hi) / 2)
        if (cp < LX_lo[kind, mid]) hi = mid - 1
        else if (cp > LX_hi[kind, mid]) lo = mid + 1
        else return LX_idc[key] = 1
    }
    return LX_idc[key] = 0
}
function lx_idstart(cp) {
    if (cp < 128) return (cp >= 97 && cp <= 122) || (cp >= 65 && cp <= 90) || cp == 36 || cp == 95
    return lx_idprop("start", cp)
}
function lx_idpart(cp) {
    if (cp < 128) return (cp >= 97 && cp <= 122) || (cp >= 65 && cp <= 90) || (cp >= 48 && cp <= 57) || cp == 36 || cp == 95
    return cp == 8204 || cp == 8205 || lx_idprop("continue", cp)
}

# code point of the UTF-8 sequence at 1-based offset i of s; byte length in LX_cpn
function lx_cpat(s, i,   k, b1, b2, b3) {
    k = ord[substr(s, i, 1)]
    LX_cpn = 1
    if (k < 128) return k
    if (k >= 240) {
        b1 = ord[substr(s, i + 1, 1)]; b2 = ord[substr(s, i + 2, 1)]; b3 = ord[substr(s, i + 3, 1)]
        LX_cpn = 4
        return (((k - 240) * 64 + b1 - 128) * 64 + b2 - 128) * 64 + b3 - 128
    }
    if (k >= 224) {
        b1 = ord[substr(s, i + 1, 1)]; b2 = ord[substr(s, i + 2, 1)]
        LX_cpn = 3
        return ((k - 224) * 64 + b1 - 128) * 64 + b2 - 128
    }
    b1 = ord[substr(s, i + 1, 1)]
    LX_cpn = 2
    return (k - 192) * 64 + b1 - 128
}
function lx_utf8(cp) {
    if (cp < 128) return sprintf("%c", cp)
    if (cp < 2048) return sprintf("%c%c", 192 + int(cp / 64), 128 + cp % 64)
    if (cp < 65536) return sprintf("%c%c%c", 224 + int(cp / 4096), 128 + int(cp / 64) % 64, 128 + cp % 64)
    return sprintf("%c%c%c%c", 240 + int(cp / 262144), 128 + int(cp / 4096) % 64, 128 + int(cp / 64) % 64, 128 + cp % 64)
}
function lx_u16(cp) {
    if (cp < 65536) return sprintf("%04x", cp)
    cp -= 65536
    return sprintf("%04x%04x", 55296 + int(cp / 1024), 56320 + cp % 1024)
}

# Parse "\uXXXX" / "\u{X...}" at offset i of s (s[i]=='\\').  Returns code point or -1;
# LX_cpn = length consumed.
function lx_uesc(s, i,   t, rest, dl, z, m) {
    if (substr(s, i + 1, 1) != "u") return -1
    if (substr(s, i + 2, 1) == "{") {
        rest = substr(s, i + 3)
        if (!match(rest, /^[0-9a-fA-F]+\}/)) return -1
        dl = RLENGTH - 1
        match(rest, /^0*/)
        z = RLENGTH
        if (z >= dl) m = 0
        else {
            m = substr(rest, z + 1, dl - z)
            if (length(m) > 6) return -1
            m = hexnum(m)
        }
        LX_cpn = dl + 4
        return m > 1114111 ? -1 : m
    }
    t = substr(s, i + 2, 4)
    if (!match(t, /^[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]/)) return -1
    LX_cpn = 6
    return hexnum(t)
}

# ---- whitespace and comments ----
function lx_skip(   w, c, c2, n, k, k2, t, len, first) {
    first = LX_pos == 1
    PS_nl = 0
    if (LX_pos == 1 && substr(LX_buf, 1, 2) == "#!") {
        LX_hb = 1
        lx_line_comment()
    }
    while (1) {
        if (LX_wo >= length(LX_buf)) return
        c = substr(LX_buf, LX_wo + 1, 1)
        if (c == " " || c == "\t") { w = lx_win(); match(w, /^[ \t]+/); lx_adv(RLENGTH); continue }
        if (c == "\n") { PS_nl = 1; LX_line++; lx_adv(1); continue }
        if (c == "\r") { PS_nl = 1; LX_line++; lx_adv(substr(LX_buf, LX_wo + 2, 1) == "\n" ? 2 : 1); continue }
        if (c == "/") {
            c2 = substr(LX_buf, LX_wo + 2, 1)
            if (c2 == "/") { lx_line_comment(); continue }
            if (c2 == "*") { if (!lx_block_comment()) return; continue }
            return
        }
        if (c == "<") {
            if (!LX_mod && substr(LX_buf, LX_wo + 1, 4) == "<!--") { lx_line_comment(); continue }
            return
        }
        if (c == "-") {
            if (!LX_mod && (first || PS_nl) && substr(LX_buf, LX_wo + 1, 3) == "-->") { lx_line_comment(); continue }
            return
        }
        if (c == "\013" || c == "\014") { lx_adv(1); continue }
        if (ord[c] >= 128) {
            w = lx_win()
            if (match(w, /^(\302\240|\357\273\277|\341\232\200|\342\200[\200\201\202\203\204\205\206\207\210\211\212\257]|\342\201\237|\343\200\200)/)) { lx_adv(RLENGTH); continue }
            if (match(w, /^\342\200[\250\251]/)) { PS_nl = 1; LX_line++; lx_adv(3); continue }
        }
        return
    }
}

function lx_line_comment(   len, k, k2, w) {
    while (1) {
        w = lx_win()
        match(w, /^[^\n\r]*/)
        len = RLENGTH
        if (len == length(w) && lx_grow()) continue
        break
    }
    w = lx_win()
    k = index(substr(w, 1, len), "\342\200\250")
    k2 = index(substr(w, 1, len), "\342\200\251")
    if (k2 && (!k || k2 < k)) k = k2
    if (k) len = k - 1
    lx_adv(len)
}
function lx_block_comment(   k, len, t, n, w) {
    while (1) {
        w = lx_win()
        k = index(substr(w, 3), "*/")
        if (k) break
        if (!lx_grow()) { lx_err("unterminated comment"); return 0 }
    }
    w = lx_win()
    len = k + 3
    t = substr(w, 1, len)
    n = gsub(/\r\n|\n|\r|\342\200[\250\251]/, "&", t)
    if (n) { PS_nl = 1; LX_line += n }
    lx_adv(len)
    return 1
}

# ---- tokens ----
function lx_next(   w, c, n, p, k, slow) {
    PS_pe = PS_e; PS_pl = PS_ln
    if (PS_t == "eof" && PS_eoferr) return
    lx_skip()
    if (PS_t == "eof" && PS_eoferr) return
    PS_s = LX_pos; PS_ln = LX_line; PS_esc = 0; PS_oct = 0
    c = substr(LX_buf, LX_wo + 1, 1)
    if (c == "") { PS_t = "eof"; PS_v = ""; PS_e = LX_pos; return }
    if (c == "{" || c == "}" || c == "(" || c == ")" || c == "[" || c == "]" ||
        c == ";" || c == "," || c == ":" || c == "~" || c == "@") {
        PS_t = "p"; PS_v = c; lx_adv(1); PS_e = LX_pos
        return
    }
    w = lx_win()
    slow = 0
    if (match(w, /^[A-Za-z_$][A-Za-z0-9_$]*/)) {
        n = RLENGTH
        while (n == length(w) && lx_grow()) {
            w = lx_win()
            match(w, /^[A-Za-z_$][A-Za-z0-9_$]*/)
            n = RLENGTH
        }
        k = substr(w, n + 1, 1)
        if (k != "\\" && ord[k] < 128) {
            PS_t = "id"; PS_v = substr(w, 1, n); lx_adv(n); PS_e = LX_pos
            return
        }
        slow = 1
    }
    if (c ~ /[0-9]/ || (c == "." && substr(w, 2, 1) ~ /[0-9]/)) { lx_number(); PS_e = LX_pos; return }
    if (c == "\"" || c == "'") { lx_string(c); PS_e = LX_pos; return }
    if (c == "`") { lx_template(2); PS_e = LX_pos; return }
    if (c == "#") {
        lx_adv(1)
        PS_t = "priv"
        if (!lx_ident()) lx_err("invalid private name")
        PS_e = LX_pos
        return
    }
    if (slow || c == "\\" || ord[c] >= 128) {
        PS_t = "id"
        if (!lx_ident()) lx_err("invalid character")
        PS_e = LX_pos
        return
    }
    PS_t = "p"
    if (match(w, /^(>>>=|\.\.\.|===|!==|\*\*=|<<=|>>=|>>>|&&=|\|\|=|\?\?=)/)) p = substr(w, 1, RLENGTH)
    else if (match(w, /^(=>|==|!=|<=|>=|&&|\|\||\?\?|\?\.|\+\+|--|\+=|-=|\*=|\/=|%=|&=|\|=|\^=|<<|>>|\*\*)/)) {
        p = substr(w, 1, RLENGTH)
        if (p == "?." && substr(w, 3, 1) ~ /[0-9]/) p = "?"
    } else if (index("{}()[];,<>+-*%&|^!~?:=.@/", c)) p = c
    else { lx_err("unexpected character"); return }
    PS_v = p
    lx_adv(length(p))
    PS_e = LX_pos
}

# Identifier at LX_w (with escapes / non-ASCII); sets PS_v, PS_esc; advances.
function lx_ident(   w, i, name, c, cp, first, n) {
    w = lx_win(); i = 1; name = ""; first = 1; PS_esc = 0
    while (1) {
        if (i + 64 > length(w) && lx_grow()) w = lx_win()
        c = substr(w, i, 1)
        if (c == "") break
        if (c == "\\") {
            cp = lx_uesc(w, i)
            if (cp < 0) return 0
            n = LX_cpn
            if (first ? !lx_idstart(cp) : !lx_idpart(cp)) return 0
            name = name lx_utf8(cp); i += n; PS_esc = 1
        } else if (ord[c] >= 128) {
            cp = lx_cpat(w, i); n = LX_cpn
            if (first ? !lx_idstart(cp) : !lx_idpart(cp)) { if (first) return 0; break }
            name = name substr(w, i, n); i += n
        } else if ((c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || c == "_" || c == "$" || (!first && c >= "0" && c <= "9")) {
            name = name c; i++
        } else break
        first = 0
    }
    if (first) return 0
    PS_v = name
    lx_adv(i - 1)
    return 1
}

function lx_sepok(d, re) {
    # d: digit text possibly with separators; ok if digits (no leading/trailing/double _)
    if (re == "x") return d ~ /^[0-9a-fA-F]+(_[0-9a-fA-F]+)*$/
    if (re == "o") return d ~ /^[0-7]+(_[0-7]+)*$/
    if (re == "b") return d ~ /^[01]+(_[01]+)*$/
    return d ~ /^[0-9]+(_[0-9]+)*$/
}

function lx_number(   w, c, c2, p, ip, fp, ep, t, n, kind, big, nc, cp, q, c3) {
    w = lx_win(); c = substr(w, 1, 1); c2 = tolower(substr(w, 2, 1))
    big = 0; PS_t = "num"
    if (c == "0" && (c2 == "x" || c2 == "o" || c2 == "b")) {
        if (c2 == "x") match(w, /^0[xX][0-9a-fA-F_]*/)
        else if (c2 == "o") match(w, /^0[oO][0-9_]*/)
        else match(w, /^0[bB][0-9_]*/)
        n = RLENGTH
        ip = substr(w, 3, n - 2)
        if (!lx_sepok(ip, c2)) { lx_err("invalid numeric literal"); return }
        gsub(/_/, "", ip)
        kind = (c2 == "x" ? "hex" : (c2 == "o" ? "oct" : "bin"))
        t = "0" c2 ip
        if (substr(w, n + 1, 1) == "n") { big = 1; n++ }
    } else {
        n = 0; ip = ""; fp = ""; ep = ""; kind = "dec"
        if (c != ".") {
            match(w, /^[0-9_]+/); n = RLENGTH; ip = substr(w, 1, n)
            if (substr(ip, 1, 1) == "0" && length(ip) > 1) {
                if (ip ~ /_/) { lx_err("numeric separator after leading zero"); return }
                if (ip ~ /^0[0-7]+$/) {
                    kind = "legacy"
                    PS_t = "num"; PS_v = ip; PS_k = kind; PS_oct = 1
                    lx_adv(n)
                    if (!lx_numend()) lx_err("identifier directly after number")
                    return
                }
                kind = "nod"
            } else if (!lx_sepok(ip, "d")) { lx_err("invalid numeric literal"); return }
        }
        if (substr(w, n + 1, 1) == ".") {
            q = n + 2; c3 = substr(w, q, 1)
            while (c3 != "" && index("0123456789_", c3) > 0) { q++; c3 = substr(w, q, 1) }
            fp = substr(w, n + 2, q - n - 2)
            if (fp != "" && !lx_sepok(fp, "d")) { lx_err("invalid numeric literal"); return }
            n += 1 + (q - n - 2)
            kind = (kind == "nod" ? "nod" : "dec")
            if (ip == "" && fp == "") { lx_err("invalid numeric literal"); return }
            t = "f"
        }
        if (substr(w, n + 1, 1) ~ /[eE]/) {
            q = n + 2; c3 = substr(w, q, 1)
            if (c3 == "+" || c3 == "-") { q++; c3 = substr(w, q, 1) }
            if (c3 != "" && index("0123456789", c3) > 0) {
                nc = q; q++; c3 = substr(w, q, 1)
                while (c3 != "" && index("0123456789_", c3) > 0) { q++; c3 = substr(w, q, 1) }
                ep = substr(w, n + 2, q - n - 2)
                p = ep; sub(/^[+-]/, "", p)
                if (!lx_sepok(p, "d")) { lx_err("invalid numeric literal"); return }
                n = q - 1
                t = "f"
            }
        }
        if (t == "" && kind == "dec" && substr(w, n + 1, 1) == "n") { big = 1; n++ }
        else if (t == "" && kind == "nod" && substr(w, n + 1, 1) == "n") { lx_err("invalid BigInt literal"); return }
        t = ip (fp != "" || index(substr(w, 1, n), ".") ? "." fp : "")
        if (ep != "") t = t "e" ep
        if (substr(t, 1, 1) == ".") t = "0" t
        gsub(/_/, "", t)
        if (big) { t = ip; gsub(/_/, "", t) }
        if (kind == "nod") PS_oct = 1
    }
    PS_t = big ? "big" : "num"; PS_v = t; PS_k = kind
    lx_adv(n)
    if (!lx_numend()) lx_err("identifier directly after number")
}

# after a numeric literal: next char must not start/continue an identifier
function lx_numend(   c, cp, w) {
    w = lx_win(); c = substr(w, 1, 1)
    if (c == "") return 1
    if (c ~ /[A-Za-z0-9_$\\]/) return 0
    if (ord[c] >= 128) { cp = lx_cpat(w, 1); return !lx_idpart(cp) }
    return 1
}

# Decode escapes in s (text between quotes or template body, CR/CRLF normalised
# for templates by the caller).  Returns UTF-16 hex.  Sets LX_bad (reason or "")
# and LX_oct (legacy octal / \8 \9 seen).
function lx_unescape(s, tpl,   n, parts, k, t, out, lit, c, cp, m, e) {
    LX_bad = ""; LX_oct = 0
    if (index(s, "\\") == 0) return utf16(s)
    n = split(s, parts, "\\")
    out = utf16(parts[1]); lit = 0
    for (k = 2; k <= n; k++) {
        t = parts[k]
        if (lit) { out = out utf16(t); lit = 0; continue }
        if (t == "") { out = out "005c"; lit = 1; continue }
        c = substr(t, 1, 1)
        if (c == "n") out = out "000a" utf16(substr(t, 2))
        else if (c == "t") out = out "0009" utf16(substr(t, 2))
        else if (c == "r") out = out "000d" utf16(substr(t, 2))
        else if (c == "b") out = out "0008" utf16(substr(t, 2))
        else if (c == "f") out = out "000c" utf16(substr(t, 2))
        else if (c == "v") out = out "000b" utf16(substr(t, 2))
        else if (c == "x") {
            if (!match(t, /^x[0-9a-fA-F][0-9a-fA-F]/)) { LX_bad = "invalid hex escape"; return "" }
            out = out sprintf("%04x", hexnum(substr(t, 2, 2))) utf16(substr(t, 4))
        } else if (c == "u") {
            cp = lx_uesc("\\" t, 1)
            if (cp < 0) { LX_bad = "invalid unicode escape"; return "" }
            out = out lx_u16(cp) utf16(substr(t, LX_cpn))
        } else if (c ~ /[0-7]/) {
            if (c == "0" && substr(t, 2, 1) !~ /[0-9]/) out = out "0000" utf16(substr(t, 2))
            else {
                if (tpl) { LX_bad = "octal escape in template"; return "" }
                LX_oct = 1
                match(t, /^([0-3][0-7][0-7]|[0-7][0-7]?)/)
                m = RLENGTH
                out = out sprintf("%04x", oct_val(substr(t, 1, m))) utf16(substr(t, m + 1))
            }
        } else if (c == "8" || c == "9") {
            if (tpl) { LX_bad = "invalid escape in template"; return "" }
            LX_oct = 1
            out = out utf16(t)
        } else if (c == "\n") out = out utf16(substr(t, 2))
        else if (c == "\r") out = out utf16(substr(t, substr(t, 2, 1) == "\n" ? 3 : 2))
        else if (substr(t, 1, 3) == "\342\200\250" || substr(t, 1, 3) == "\342\200\251") out = out utf16(substr(t, 4))
        else out = out utf16(t)
    }
    return out
}
function oct_val(d,   i, v) {
    for (i = 1; i <= length(d); i++) v = v * 8 + substr(d, i, 1)
    return v
}

function lx_string(q,   m, body, len, t, n, hexv, w) {
    while (1) {
        w = lx_win()
        if (q == "\"") m = match(w, /^"([^"\\\n\r]|\\(\r\n|.))*"/)
        else m = match(w, /^'([^'\\\n\r]|\\(\r\n|.))*'/)
        if (m && RLENGTH < length(w)) break
        if (m && !lx_grow()) break
        if (!m && !lx_grow()) { lx_err("unterminated string literal"); return }
    }
    w = lx_win()
    len = RLENGTH
    body = substr(w, 2, len - 2)
    hexv = lx_unescape(body, 0)
    if (LX_bad != "") { lx_err(LX_bad); return }
    PS_t = "str"; PS_v = hexv; PS_oct = LX_oct
    t = substr(w, 1, len)
    n = gsub(/\r\n|\n|\r|\342\200[\250\251]/, "&", t)
    lx_adv(len)
    LX_line += n
}

# Template chunk starting at offset `off` of LX_w (after "`" or "}").
function lx_template(off,   i, w, m, chunk, body, c, c2, raw, n, t, len, hexv) {
    body = ""
    while (1) {
        w = lx_win(); i = off; body = ""
        while (1) {
            m = match(substr(w, i), /^([^`\\$]|\\(\r\n|.))*/)
            chunk = substr(w, i, RLENGTH); i += RLENGTH
            body = body chunk
            c = substr(w, i, 1)
            if (c == "`") { PS_tail = 1; i++; break }
            if (c == "$") {
                if (substr(w, i + 1, 1) == "{") { PS_tail = 0; i += 2; break }
                if (i + 1 > length(w)) { c = ""; break }
                body = body "$"; i++; continue
            }
            break
        }
        if (c == "`" || (c == "$")) break
        if (!lx_grow()) { lx_err("unterminated template literal"); return }
        if (0) i = i
    }
    len = i - 1
    raw = body
    gsub(/\r\n|\r/, "\n", raw)
    PS_raw = utf16(raw)
    hexv = lx_unescape(raw, 1)
    PS_t = "tpl"
    if (LX_bad != "") { PS_cok = 0; PS_v = "" } else { PS_cok = 1; PS_v = hexv }
    w = lx_win()
    t = substr(w, 1, len)
    n = gsub(/\r\n|\n|\r|\342\200[\250\251]/, "&", t)
    lx_adv(len)
    LX_line += n
}

# Re-lex the current '}' token as a template continuation.
function lx_rescan_template() {
    lx_seek(PS_s, PS_ln)
    lx_template(2)
    PS_e = LX_pos
}

# Re-lex the current '/' or '/=' token as a regular expression literal.
function lx_rescan_regex(   start, p, rest, c, endp, fl, k, kpos, t, incls) {
    start = PS_s; p = start + 1; incls = 0
    while (1) {
        if (p > LX_len) { lx_err("unterminated regular expression"); return }
        rest = substr(LX_src, p)
        if (incls) {
            if (!match(rest, /\\|\]|\n|\r/)) { lx_err("unterminated regular expression"); return }
            c = substr(rest, RSTART, 1)
            if (c == "\\") {
                if (RSTART >= length(rest) || substr(rest, RSTART + 1, 1) ~ /[\n\r]/) { lx_err("unterminated regular expression"); return }
                p += RSTART + 1
            } else if (c == "]") { incls = 0; p += RSTART }
            else { lx_err("unterminated regular expression"); return }
        } else {
            if (!match(rest, /\\|\/|\[|\n|\r/)) { lx_err("unterminated regular expression"); return }
            c = substr(rest, RSTART, 1)
            if (c == "/") { endp = p + RSTART - 1; break }
            else if (c == "\\") {
                if (RSTART >= length(rest) || substr(rest, RSTART + 1, 1) ~ /[\n\r]/) { lx_err("unterminated regular expression"); return }
                p += RSTART + 1
            } else if (c == "[") { incls = 1; p += RSTART }
            else { lx_err("unterminated regular expression"); return }
        }
    }
    t = substr(LX_src, start + 1, endp - start - 1)
    if (index(t, "\342\200\250") || index(t, "\342\200\251")) { lx_err("line terminator in regular expression"); return }
    match(substr(LX_src, endp + 1), /^[A-Za-z0-9_$]*/)
    fl = substr(LX_src, endp + 1, RLENGTH)
    kpos = endp + 1 + RLENGTH
    k = substr(LX_src, kpos, 1)
    if (k == "\\" || ord[k] >= 128) {
        if (k == "\\" || lx_idpart(lx_cpat(LX_src, kpos))) { lx_err("invalid regular expression flags"); return }
    }
    PS_t = "re"; PS_v = t; PS_f = fl
    lx_seek(kpos, PS_ln)
    PS_e = LX_pos
}
# parse.awk -- JS parser + bytecode compiler.  Entry: js_parse(source, goal, realm).
#
# goal: "script" | "module" | "eval[ strict][ fn][ method][ ctor][ field]"
#       (direct eval context flags: inherited strictness, new.target allowed,
#        super.prop allowed, super() allowed, class-field initializer).
#       Indirect eval is plain "eval".  js_parse_function(kind, params, body, realm)
#       builds new Function()/GeneratorFunction/... units (kind: "", "generator",
#       "async", "asyncgenerator").  Both return unit id, or 0 with EX set (SyntaxError).
#
# ------------------------------------------------------------------ OPCODES
# Stack top is on the right.  Op[pc], A[pc], B[pc], Line[pc].  "ref" = lazy
# reference cell (single stack slot).  Absolute pcs for jumps.
#
# Contract ops: PUSH a=valueId | NAME a | THIS | PROP | GET | SET | INIT a |
#   UPDATE a=+1/-1 b=postfix | DELETE | TYPEOF | DUP | POP | SWAP |
#   UNARY a=op(- + ! ~ void) | BINARY a=op(+ - * / % ** & | ^ << >> >>> == != ===
#   !== < > <= >= instanceof in) | JMP/JF/JT/JNULL a=pc (JF/JT/JNULL pop;
#   JNULL jumps if null OR undefined) | FUNC a=unit | CALL/NEW a=argc |
#   RET | THROW | END | TRY a=catchPC b=finallyPC (0 if absent) | ENDTRY |
#   OBJECT | ARRAY | FIELD | APPEND | HOLE | AWAIT | REGEXP a=src b=flags |
#   SCOPE | UNSCOPE
#   CALL b: bit0 (1) = callee is the bare identifier `eval` (direct eval candidate;
#           eval context flags come from Unit metadata of the calling unit);
#           bit1 (2) = proper tail call position (strict code only).
#   FIELD b=1: key/value pair came from syntactic anonymous function/class definition
#           with a computed key: SetFunctionName(value, key).  (Non computed names are
#           pre-set in Fname[unit].)
#   HOLE: array at TOS, length += 1 (elision).
#   CATCH a=name: SCOPE; declare a (let); INIT a from the exception on stack.
#           Optional/pattern catch binding: compiler emits POP / SCOPE+LET+pattern.
#   JMP/JF/... targets are absolute pcs.
#
# New ops (stack effect):
#   PICK a        copy S[top-a] to top (PICK 0 == DUP)
#   TOSTR         v -> ToString(v)           (templates; Symbol throws)
#   TOKEY         v -> ToPropertyKey(v)      (computed keys in literals/classes)
#   JNUND a       v -> (pop) ; jump if v !== undefined       (default values)
#   JNNULL a      v -> (pop) ; jump if v is neither null nor undefined
#   OPT a         TOS is value or ref.  Value (ref resolved ONCE; ref keeps cached
#                 value so later GET/CALL does not re-evaluate) nullish => pop TOS and
#                 jump a; else leave TOS (ref or value) unchanged.  (optional chaining)
#   CALLA/NEWA    callee, argsArray -> result   (spread calls; b flags like CALL)
#   SPREAD        array, iterable -> array      (append all iterated values)
#   SPREADOBJ     obj, src -> obj               (CopyDataProperties, enumerable)
#   PROTO         obj, v -> obj                 (`__proto__: v` literal form)
#   OMETH a=g|s|m obj, key, fn -> obj           (object literal method/get/set; sets
#                 HomeObject=obj, SetFunctionName(fn,key,prefix get/set), enumerable)
#   ARG a         push arguments[a] (undefined if absent)
#   REST a        push new array of arguments[a..]
#   ARGS          push new array of all actual arguments (no iteration protocol use)
#   BODYSCOPE     Only emitted when ParamExprs[u]: instantiate Decls[u] in a fresh
#                 var scope on top of the parameter scope; var names equal to a
#                 parameter name start with that parameter's value.
#   GENSTART      generators: end of param prologue; create the generator object,
#                 suspend, return it to the caller.
#   YIELD         v -> sent value   (async generators: compiler emits AWAIT first)
#   YIELDSTAR     rec, received -> result; self re-executing delegation step (sync and
#                 async per GETITER kind); see below.
#   NEWTARGET | IMPORTMETA | NORMAL (push normal completion record for FINALLY)
#   IMPORT a=phase("" "defer" "source") b=1 if options arg:  spec[,opts] -> promise
#   LET a | CONST a | VAR a   declare binding in innermost scope (let/const in TDZ;
#                 VAR = initialised undefined, no-op if exists in that scope)
#   RENEW         replace innermost scope by a copy (per-iteration let bindings)
#   WITH          obj -> (pushes object environment scope; UNSCOPE pops)
#   FCOPY a       Annex B.3.3: read binding a in innermost scope, store into the var
#                 scope binding a; silently skipped when no such var binding.
#   SETCV         v -> (completion value register = v)       GETCV -> v
#                 END of script/eval units returns the completion value register.
#   TEMPLATE a    push cached template object for site a (Tpl* tables below)
#   RTCHK         TOS must be object-coercible else TypeError (keeps value)
#   OBJREST       src, keysArray -> restObject
#   GETITER a     iterable -> iterator record (a=1 async iterator)
#   ITERSTEP a    rec at S[top-a]; push next value, or undefined (marking done)
#   ITERREST a    rec at S[top-a]; push array of remaining values
#   ITERNEXT a=pc for-of: rec at TOS; next value pushed, or (done) jump a, rec stays
#   ITERCLOSE     rec -> ; if not done: IteratorClose (normal completion)
#   ITERFIN       rec, completionRecord -> completionRecord; closes iterator if not done:
#                 throw completion suppresses errors, return completion propagates
#   FINALLY       pops completion record, resumes: normal=continue, throw, return
#   ITERCALL/ITERRES a=pc   for-await (see below)
#   FORIN         obj -> keyIterator;   FORINNEXT a=pc: push next key, or jump a
#                 (keyIterator stays on stack; compiler POPs it)
#   CLASS a=ctorUnit b=hasHeritage: [heritage] -> F, proto   (F=constructor function)
#   PRIVDECL a    declare private name a in the class private env
#   PRIVKEY a     push private-name value (for PROP / FIELDDEF key)
#   PRIVIN a      obj -> bool   (#a in obj)
#   METHOD a=m|g|s b=static:  F,proto,key,fn -> F,proto   (home object=target, non-enumerable)
#   PRIVMETH a=name b="m|g|s" with optional leading "s" for static: F,proto,fn -> F,proto
#   FIELDDEF a=field|block b=static: F,proto,key,fn -> F,proto  (key U for block; fn is the
#                 initializer / static-block unit closure, home object = target)
#   STATICINIT    F,proto -> F   run static fields / blocks in order (after class
#                 binding initialised)
#   SUPERCALL a=argc | SUPERCALLA (args array) | SUPERPROP key -> ref
#
# ------------------------------------------------------------------ UNIT TABLES
# Start Strict Fname Params Param[u,i] Async Arrow Generator Decls Dname Dkind Dunit (contract)
# Dkind: var let const function fvar (Annex B function-in-block var, optional, created
#   only if not conflicting; FCOPY skips if missing).  class declarations are let.
# Kind[u]: script module eval function arrow method get set class derived field static
# Length[u] (function .length), Simple[u] (simple parameter list), ParamExprs[u],
# PNames[u]/PName[u,i] (all bound parameter names, when !Simple: create as TDZ),
# SelfBind[u] (named function expression: own-name immutable binding),
# UsesArgs[u], UsesEval[u] (direct eval inside, incl nested arrows), UsesThis[u],
# DefaultCtor[u] (synthesised class constructor; derived passes args through),
# SrcId[u] SrcPos[u] SrcLen[u] + js_source(u) -> raw source text (Function.prototype.toString)
# Module: Imports[u] Spec Imported Local ImportType (contract) + ImportPhase[u,i]
#   ("" | defer | source); Exports[u] Exported[u,i] ELocal[u,i] ESpec[u,i] (re-export
#   module specifier or "") EImported[u,i] ("*" for export * [as ns] from) EType[u,i];
#   Reqs[u] ReqSpec[u,i] ReqType[u,i] ReqPhase[u,i] ordered unique module requests;
#   HasTLA[u].  `export default expr` binds local "*default*".
# Templates: Tpl[site] count, TplCooked[site,i] value id (U if invalid escape),
#   TplRaw[site,i] value id.

# ==================================================================== PARSER
# Pass 1 builds an AST in flat arrays PS_* (reset on every js_parse) while
# checking early errors; pass 2 (compile.awk) walks it and emits bytecode.
#   PS_T[n] type  PS_A..PS_D[n] operands  PS_L[n] line  PS_N[n]/PS_K[n,i] child list
# Function-like nodes ("fn") carry FN_*[n] records.  Scope bookkeeping uses SC_*.

function ps_error(msg, line) {
    if (PS_err == "") { PS_err = msg; PS_errline = line }
    PS_t = "eof"; PS_v = ""; PS_eoferr = 1
}

function ps_node(t, a, b, c, d,   n) {
    n = ++PS_nn
    PS_T[n] = t; PS_A[n] = a; PS_B[n] = b; PS_C[n] = c; PS_D[n] = d
    PS_N[n] = 0; PS_L[n] = PS_ln; DC_n[n] = 0
    return n
}
function ps_push(n, child) {
    if (child && child == PS_emptyblock) return
    PS_K[n, ++PS_N[n]] = child
}

function ps_next() { lx_next() }
function ps_is(p) { return PS_t == "p" && PS_v == p }
function ps_isid(name) { return PS_t == "id" && PS_v == name && !PS_esc }
function ps_eat(p) { if (PS_t == "p" && PS_v == p) { lx_next(); return 1 } return 0 }
function ps_expect(p) {
    if (PS_t == "p" && PS_v == p) { lx_next(); return 1 }
    ps_error("expected '" p "' but found '" PS_v "'", PS_ln)
    return 0
}
function ps_eatid(name) { if (ps_isid(name)) { lx_next(); return 1 } return 0 }
function ps_expectid(name) {
    if (ps_isid(name)) { lx_next(); return 1 }
    ps_error("expected '" name "'", PS_ln)
    return 0
}
function ps_semi() {
    if (PS_t == "p" && PS_v == ";") { lx_next(); return }
    if ((PS_t == "p" && PS_v == "}") || PS_t == "eof" || PS_nl) return
    ps_error("unexpected token '" PS_v "' (missing semicolon)", PS_ln)
}
function ps_unexpected() {
    ps_error("unexpected token " (PS_t == "eof" ? "end of input" : "'" PS_v "'"), PS_ln)
}

# peek the token after the current one; leaves lexer state untouched.
# Results in PK_t PK_v PK_nl PK_esc.
function ps_peek() {
    lx_save(90)
    lx_next()
    PK_t = PS_t; PK_v = PS_v; PK_nl = PS_nl; PK_esc = PS_esc
    lx_restore(90)
}
function ps_peekis(p) { ps_peek(); return PK_t == "p" && PK_v == p }

function ps_initwords(   n, i, w) {
    n = split("break case catch class const continue debugger default delete do else enum export extends false finally for function if import in instanceof new null return super switch this throw true try typeof var void while with", w, " ")
    for (i = 1; i <= n; i++) PS_rsv[w[i]] = 1
    n = split("implements interface let package private protected public static yield", w, " ")
    for (i = 1; i <= n; i++) PS_srsv[w[i]] = 1
    PS_protohex = utf16("__proto__")
    PS_inited = 1
}

# Identifier reference / binding / label validity.  kind: "ref" "bind" "label"
function ps_chkid(name, esc, kind) {
    if (name in PS_rsv) { ps_error("unexpected reserved word '" name "'", PS_ln); return 0 }
    if (PS_strict && (name in PS_srsv)) { ps_error("unexpected strict mode reserved word '" name "'", PS_ln); return 0 }
    if (name == "yield" && (PS_ingen || PS_strict)) { ps_error("'yield' is reserved here", PS_ln); return 0 }
    if (name == "await" && (PS_awaitres || PS_inasync)) { ps_error("'await' is reserved here", PS_ln); return 0 }
    if (PS_strict && kind == "bind" && (name == "eval" || name == "arguments")) { ps_error("invalid binding name '" name "' in strict mode", PS_ln); return 0 }
    if (name == "await") PS_awc++
    return 1
}

# ------------------------------------------------------------------ scopes
# SC_type: fn block catch switch for.  Keys (s,name): SC_lex[kind], SC_var, SC_par, SC_cp.
function sc_clearall(   k) {
    for (k in SC_lex) delete SC_lex[k]
    for (k in SC_var) delete SC_var[k]
    for (k in SC_par) delete SC_par[k]
    for (k in SC_cp) delete SC_cp[k]
    SC_n = 0; SC_cur = 0; DL_n = 0; CA_n = 0
}
function sc_touch(s, nm) { SC_names[s, ++SC_nm[s]] = nm }
function sc_push(type,   s) {
    s = ++SC_n
    SC_type[s] = type; SC_parent[s] = SC_cur; SC_nm[s] = 0; SC_nc[s] = 0; SC_dl[s] = 0
    SC_cur = s
    return s
}
# pop; returns the declaration list id of the lexical declarations (0 if none)
function sc_pop(   s, i, c, nm, par, keep, node, k, hoist) {
    s = SC_cur; par = SC_parent[s]
    for (i = 1; i <= SC_nc[s]; i++) {
        c = SC_cand[s, i]; nm = CA_name[c]; node = CA_node[c]
        keep = 1
        if (SC_type[s] == "fn") {
            if ((s, nm) in SC_lex || (s, nm) in SC_par) keep = 0
        } else if ((s, nm) in SC_lex && CA_org[c] != s) keep = 0
        if (!keep) continue
        if (SC_type[s] == "fn") {
            FN_hoist[node] = 1
            fn_addvar(PS_fn, nm, 1)
        } else {
            CA_org[c] = 0
            SC_cand[par, ++SC_nc[par]] = c
        }
    }
    for (i = 1; i <= SC_nm[s]; i++) {
        nm = SC_names[s, i]
        delete SC_lex[s, nm]; delete SC_var[s, nm]; delete SC_par[s, nm]; delete SC_cp[s, nm]
    }
    SC_nm[s] = 0
    SC_cur = par
    return SC_dl[s]
}
function dl_add(s, kind, name, node,   d, i) {
    d = SC_dl[s]
    if (!d) { d = SC_dl[s] = ++DL_n; DL_c[d] = 0; DL_using[d] = 0 }
    i = ++DL_c[d]
    DL_name[d, i] = name; DL_kind[d, i] = kind; DL_node[d, i] = node
}
# record a var / annexB var name in a function's hoisted list
function fn_addvar(f, name, annexb,   i) {
    if ((f, name) in FV_has) {
        return
    }
    FV_has[f, name] = 1
    i = ++FV_n[f]
    FV_name[f, i] = name; FV_ab[f, i] = annexb
}
function sc_declvar(name, forof,   s) {
    for (s = SC_cur; s; s = SC_parent[s]) {
        if ((s, name) in SC_lex) { ps_error("redeclaration of '" name "'", PS_ln); return }
        if (!((s, name) in SC_var)) { SC_var[s, name] = 1; sc_touch(s, name) }
        if (SC_type[s] == "fn") break
    }
    fn_addvar(PS_fn, name, 0)
}
# function declaration directly in a function/script body (var-like)
function sc_declfntop(name, node,   s) {
    s = SC_cur
    if ((s, name) in SC_lex) { ps_error("redeclaration of '" name "'", PS_ln); return }
    if (!((s, name) in SC_var)) { SC_var[s, name] = 1; sc_touch(s, name) }
    FF_node[PS_fn, ++FF_n[PS_fn]] = node
    fn_addvar(PS_fn, name, 0)
    FV_isfn[PS_fn, name] = 1
}
# let const class, module-level / block-level function declarations.
# kind: let const class function (strict or special) bfn (sloppy plain block function)
function sc_decllex(kind, name, node,   s, old) {
    s = SC_cur
    if ((s, name) in SC_lex) {
        old = SC_lex[s, name]
        if (!(old == "bfn" && kind == "bfn")) { ps_error("redeclaration of '" name "'", PS_ln); return }
        SC_lex[s, name] = kind
        dl_add(s, "function", name, node)
        return
    }
    if ((s, name) in SC_var || (s, name) in SC_cp || (s, name) in SC_par) { ps_error("redeclaration of '" name "'", PS_ln); return }
    SC_lex[s, name] = kind; sc_touch(s, name)
    dl_add(s, kind == "bfn" || kind == "function" ? "function" : kind, name, node)
}
function sc_declparam(name) {
    if (!((SC_cur, name) in SC_par)) { SC_par[SC_cur, name] = 1; sc_touch(SC_cur, name) }
}
function sc_addcand(name, node,   c) {
    c = ++CA_n
    CA_name[c] = name; CA_node[c] = node; CA_org[c] = SC_cur
    SC_cand[SC_cur, ++SC_nc[SC_cur]] = c
}

# ------------------------------------------------------------------ expressions

# is n an unparenthesised identifier or member expression valid as simple target?
function ps_simpletarget(n,   t) {
    t = PS_T[n]
    if (t == "id") {
        if (PS_strict && (PS_A[n] == "eval" || PS_A[n] == "arguments")) return 0
        return 1
    }
    if (t == "member") return 1
    if (t == "call") return !PS_strict
    if (t == "paren") return ps_simpletarget(PS_A[n])
    return 0
}

function ps_isassignop(op) {
    return op == "=" || op == "+=" || op == "-=" || op == "*=" || op == "/=" || op == "%=" || op == "**=" || op == "<<=" || op == ">>=" || op == ">>>=" || op == "&=" || op == "|=" || op == "^=" || op == "&&=" || op == "||=" || op == "??="
}


# anonymous function definition (for name inference)?
function ps_isanonfn(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    if (PS_T[n] == "fn") return FN_name[n] == "" && !FN_decl[n]
    if (PS_T[n] == "class") return PS_A[n] == ""
    return 0
}


function ps_binprec(   v) {
    if (PS_t == "p") {
        v = PS_v
        if (v == "??") return 1
        if (v == "||") return 2
        if (v == "&&") return 3
        if (v == "|") return 4
        if (v == "^") return 5
        if (v == "&") return 6
        if (v == "==" || v == "!=" || v == "===" || v == "!==") return 7
        if (v == "<" || v == ">" || v == "<=" || v == ">=") return 8
        if (v == "<<" || v == ">>" || v == ">>>") return 9
        if (v == "+" || v == "-") return 10
        if (v == "*" || v == "/" || v == "%") return 11
        if (v == "**") return 12
        return 0
    }
    if (PS_t == "id" && !PS_esc) {
        if (PS_v == "instanceof") return 8
        if (PS_v == "in" && !PS_noin) return 8
    }
    return 0
}

function ps_islog(n, op) { return PS_T[n] == "logic" && PS_A[n] == op }

function ps_isidref(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    return PS_T[n] == "id"
}
function ps_isprivmember(n) {
    while (PS_T[n] == "paren") n = PS_A[n]
    if (PS_T[n] == "chain") n = PS_A[n]
    return PS_T[n] == "member" && PS_C[n] == "priv"
}




# argument list into list of node n; PS_cvd handled by caller if cover is needed



# after '.' or '?.': IdentifierName or private name
function ps_member_name(base, optional,   n, line) {
    line = PS_ln
    if (PS_t == "id") {
        n = ps_node("member", base, utf16(PS_v), "dot", optional)
    } else if (PS_t == "priv") {
        ps_privuse(PS_v)
        n = ps_node("member", base, PS_v, "priv", optional)
    } else { ps_unexpected(); return base }
    PS_L[n] = line
    if (PS_T[base] == "super" && PS_t == "priv") ps_error("super private access", line)
    lx_next()
    return n
}

function ps_noteeval(   f) {
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_useseval[f] = 1; FN_usesargs[f] = 1; FN_usesthis[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}

# ---- template literals ----

# ---- primary ----

function ps_checkregex(body, flags, line,   i, c, seen, msg) {
    for (i = 1; i <= length(flags); i++) {
        c = substr(flags, i, 1)
        if (index("dgimsuvy", c) == 0 || index(seen, c)) { ps_error("invalid regular expression flags", line); return }
        seen = seen c
    }
    if (index(flags, "u") && index(flags, "v")) { ps_error("invalid regular expression flags", line); return }
    msg = regex_check(body, flags)
    if (msg != "") ps_error("invalid regular expression: " msg, line)
}

function ps_fusethis(   f) {
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_usesthis[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}
function ps_usesargs(   f) {
    if (PS_noargs) { ps_error("'arguments' is not allowed in class field initializer or static block", PS_ln); return }
    for (f = PS_fn; f; f = PS_fnparent[f]) {
        FN_usesargs[f] = 1
        if (FN_kind[f] != "arrow") break
    }
}

function ps_super(   line, n, a) {
    line = PS_ln
    lx_next()
    if (ps_is("(")) {
        if (!PS_sc) { ps_error("'super' call outside derived constructor", line); return 0 }
        n = ps_node("supercall"); PS_L[n] = line
        ps_args(n)
        ps_fusethis()
        return n
    }
    if (ps_is(".") || ps_is("[")) {
        if (!PS_sp) { ps_error("'super' property outside method", line); return 0 }
        ps_fusethis()
        return ps_node("super")
    }
    ps_error("unexpected 'super'", line)
    return 0
}

function ps_import_expr(   line, n, a, ph, o) {
    line = PS_ln
    lx_next()
    if (ps_is(".")) {
        lx_next()
        if (ps_isid("meta")) {
            if (!PS_module) { ps_error("import.meta outside module", line); return 0 }
            lx_next()
            return ps_node("importmeta")
        }
        if (ps_isid("source") || ps_isid("defer")) {
            ph = PS_v
            lx_next()
            if (!ps_is("(")) { ps_unexpected(); return 0 }
        } else { ps_unexpected(); return 0 }
    }
    if (!ps_is("(")) { ps_error("unexpected 'import'", line); return 0 }
    lx_next()
    n = ps_node("import", 0, 0, ph); PS_L[n] = line
    in0 = PS_noin; PS_noin = 0
    PS_A[n] = ps_assign()
    if (ps_eat(",")) {
        if (!ps_is(")")) {
            if (ph != "") { ps_error("import phase takes one argument", line); return n }
            PS_B[n] = ps_assign()
            ps_eat(",")
        }
    }
    PS_noin = in0
    ps_expect(")")
    return n
}

# ---- array / object literals (also cover grammar for patterns) ----

# property key: sets PS_pk (UTF-16 hex), PS_pkc (computed node), PS_pkt
function ps_numkey(t, digits, kind,   id) {
    if (t == "big") {
        id = big_parse(digits)
        if (!id) { unsupported("BigInt literal " digits); return "" }
        return str_hex(tostr(id))
    }
    return str_hex(tostr(ps_numval(digits, kind)))
}
# number literal text -> JS number value id
function ps_numval(digits, kind,   i, v) {
    if (kind == "legacy") {
        for (i = 1; i <= length(digits); i++) v = v * 8 + substr(digits, i, 1)
        return num(v)
    }
    return tonum(str(digits))
}


# one property definition in an object literal.  node "prop": A=key hex, B=value,
# C=kind (init short shortinit method get set spread proto), D=computed key node

# ------------------------------------------------------------------ cover grammar -> patterns
# Convert expression node n (array/object literal, assignment, target) to a pattern in place.
# bind=1: binding pattern (arrow parameters); bind=0: assignment pattern.
function ps_topattern(n, bmode,   t, i, e, c, p, k, cnt) {
    t = PS_T[n]
    if (t == "id") {
        if (PS_strict && (PS_A[n] == "eval" || PS_A[n] == "arguments")) return 0
        return 1
    }
    if (t == "member") return !bmode
    if (t == "paren") {
        if (bmode) return 0
        e = PS_A[n]
        while (PS_T[e] == "paren") e = PS_A[e]
        if (PS_T[e] == "call" || PS_T[e] == "chain") return 0
        return ps_simpletarget(e)
    }
    if (t == "arr" || t == "arrpat") {
        PS_T[n] = "arrpat"
        cnt = PS_N[n]
        for (i = 1; i <= cnt; i++) {
            e = PS_K[n, i]
            if (PS_T[e] == "hole") continue
            if (PS_T[e] == "spread" || PS_T[e] == "rest") {
                if (i != cnt || PS_D[n]) return 0
                PS_T[e] = "rest"
                if (!ps_toarg(PS_A[e], bmode)) return 0
                continue
            }
            if (!ps_toelem(e, bmode)) return 0
        }
        return 1
    }
    if (t == "obj" || t == "objpat") {
        PS_T[n] = "objpat"
        cnt = PS_N[n]
        for (i = 1; i <= cnt; i++) {
            p = PS_K[n, i]
            if (PS_T[p] == "pprop") { if (!ps_toelem(PS_B[p], bmode)) return 0; continue }
            if (PS_T[p] == "rest") { if (i != cnt || !ps_toarg(PS_A[p], bmode)) return 0; continue }
            k = PS_C[p]
            if (k == "spread") {
                if (i != cnt || PS_D[n]) return 0
                PS_T[p] = "rest"; PS_A[p] = PS_B[p]
                e = PS_A[p]
                if (PS_T[e] == "arr" || PS_T[e] == "obj" || PS_T[e] == "arrpat" || PS_T[e] == "objpat") return 0
                if (!ps_toarg(e, bmode)) return 0
                continue
            }
            if (k == "init" || k == "proto") {
                if (!ps_toelem(PS_B[p], bmode)) return 0
            } else if (k == "short" || k == "shortinit") {
                e = PS_B[p]
                if (PS_T[e] == "default") e = PS_A[e]
                if (PS_strict && (PS_A[e] == "eval" || PS_A[e] == "arguments")) return 0
            } else return 0
            PS_T[p] = "pprop"
        }
        return 1
    }
    return 0
}
# rest argument: plain target or (array/object pattern for arrays)
function ps_toarg(n, bmode) {
    if (PS_T[n] == "assign" || PS_T[n] == "default") return 0
    return ps_topattern(n, bmode)
}
# element with optional default
function ps_toelem(e, bmode,   t, tmp) {
    t = PS_T[e]
    if (t == "assign") {
        if (PS_A[e] != "=") return 0
        tmp = PS_B[e]
        PS_T[e] = "default"; PS_A[e] = tmp; PS_B[e] = PS_C[e]
        return ps_topattern(tmp, bmode)
    }
    if (t == "default") return ps_topattern(PS_A[e], bmode)
    return ps_topattern(e, bmode)
}

# collect bound names of a pattern into FP list / declare them
function ps_declpattern(p, kind,   t, i, e) {
    t = PS_T[p]
    if (t == "id") { ps_declname(PS_A[p], kind); return }
    if (t == "default" || t == "rest") { ps_declpattern(PS_A[p], kind); return }
    if (t == "arrpat") {
        for (i = 1; i <= PS_N[p]; i++) { e = PS_K[p, i]; if (PS_T[e] != "hole") ps_declpattern(e, kind) }
        return
    }
    if (t == "objpat") {
        for (i = 1; i <= PS_N[p]; i++) {
            e = PS_K[p, i]
            if (PS_T[e] == "pprop") ps_declpattern(PS_B[e], kind)
            else ps_declpattern(PS_A[e], kind)
        }
    }
}
function ps_declname(name, kind) {
    if (kind == "var") sc_declvar(name, PS_forofvar)
    else if (kind == "let" || kind == "const") {
        if (name == "let") { ps_error("'let' is not a valid lexically bound name", PS_ln); return }
        sc_decllex(kind, name, 0)
    } else if (kind == "param") {
        sc_declparam(name)
        FP_name[PS_fn, ++FP_n[PS_fn]] = name
        if (name in PS_pnseen) PS_dup = 1
        PS_pnseen[name] = 1
    } else if (kind == "catch") {
        if ((SC_cur, name) in SC_lex) ps_error("duplicate catch parameter '" name "'", PS_ln)
        SC_lex[SC_cur, name] = "catchpat"; sc_touch(SC_cur, name)
    } else if (kind == "import") {
        if ((SC_cur, name) in SC_lex || (SC_cur, name) in SC_var) ps_error("duplicate import binding '" name "'", PS_ln)
        SC_lex[SC_cur, name] = "import"; sc_touch(SC_cur, name)
    }
}
function ps_hasexpr(p,   t, i, e) {
    t = PS_T[p]
    if (t == "default") return 1
    if (t == "rest") return ps_hasexpr(PS_A[p])
    if (t == "arrpat") {
        for (i = 1; i <= PS_N[p]; i++) { e = PS_K[p, i]; if (PS_T[e] != "hole" && ps_hasexpr(e)) return 1 }
        return 0
    }
    if (t == "objpat") {
        for (i = 1; i <= PS_N[p]; i++) {
            e = PS_K[p, i]
            if (PS_T[e] == "pprop") { if (PS_D[e] || ps_hasexpr(PS_B[e])) return 1 }
            else if (ps_hasexpr(PS_A[e])) return 1
        }
    }
    return 0
}

# name inference for anonymous function / class definitions
function ps_setname(expr, name) {
    while (PS_T[expr] == "paren") expr = PS_A[expr]
    if (PS_T[expr] == "fn") { if (FN_name[expr] == "" && !FN_decl[expr]) FN_name[expr] = name }
    else if (PS_T[expr] == "class") { if (PS_A[expr] == "") CL_inferred[expr] = name }
}

# ------------------------------------------------------------------ binding patterns
function ps_bindtarget(   n, name, esc) {
    if (ps_is("[")) return ps_bind_array()
    if (ps_is("{")) return ps_bind_object()
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) return 0
        n = ps_node("id", name)
        lx_next()
        return n
    }
    ps_unexpected()
    return 0
}

# ------------------------------------------------------------------ parenthesis, arrows
function ps_isarrow(n) { return PS_T[n] == "fn" && FN_kind[n] == "arrow" && !FN_paren[n] }


# params: seq-list of cover items -> param list node (convert to binding patterns)
function ps_arrow_from_id(idn, isasync, sp, line,   params) {
    params = ps_node("params")
    ps_push(params, idn)
    return ps_arrow(params, isasync, sp, line)
}
# async x => ...   (current token is `async`, next token is an identifier on the same line)
function ps_async_arrow_id(   sp, line, params, name, esc, idn, saveidx) {
    sp = PS_s; line = PS_ln; saveidx = 88
    lx_save(saveidx)
    lx_next()
    name = PS_v; esc = PS_esc
    if (!ps_chkid(name, esc, "bind")) { lx_restore(saveidx); return 0 }
    if (name == "await") { ps_error("'await' is not a valid async arrow parameter", line); return 0 }
    idn = ps_node("id", name)
    lx_next()
    if (!ps_is("=>") || PS_nl) { lx_restore(saveidx); return 0 }
    params = ps_node("params")
    ps_push(params, idn)
    return ps_arrow(params, 1, sp, line)
}
# async ( ... ) call or arrow head; current token is `async`, next is "(" same line
function ps_args_cover(n,   in0, trail) {
    ps_expect("(")
    in0 = PS_noin; PS_noin = 0
    trail = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("spread", ps_assign()))
        } else ps_push(n, ps_assign())
        if (!ps_is(")")) {
            if (!ps_expect(",")) break
            if (ps_is(")")) trail = 1
        }
    }
    AC_trail[n] = trail
    PS_noin = in0
    ps_expect(")")
}

# ------------------------------------------------------------------ functions
function ps_ctxpush(   d) {
    d = ++CX_d
    CX_strict[d] = PS_strict; CX_inasync[d] = PS_inasync; CX_ingen[d] = PS_ingen
    CX_awaitres[d] = PS_awaitres; CX_infn[d] = PS_infn; CX_nt[d] = PS_nt; CX_sp[d] = PS_sp
    CX_sc[d] = PS_sc; CX_inparam[d] = PS_inparam; CX_noargs[d] = PS_noargs
    CX_inloop[d] = PS_inloop; CX_insw[d] = PS_insw; CX_lblbase[d] = PS_lblbase; CX_nlbl[d] = PS_nlbl
    CX_noin[d] = PS_noin; CX_cvd[d] = PS_cvd; CX_fn[d] = PS_fn; CX_top[d] = PS_fnkind_top
    CX_ci[d] = PS_ci; CX_cil[d] = PS_cil; CX_dup[d] = PS_dup; CX_forofvar[d] = PS_forofvar
    CX_clo[d] = PS_clocnt
    CX_ac[d] = PS_ac; CX_yc[d] = PS_yc; CX_awc[d] = PS_awc
    PS_ac = 0; PS_yc = 0; PS_awc = 0
}
function ps_ctxpop(   d) {
    d = CX_d--
    PS_strict = CX_strict[d]; PS_inasync = CX_inasync[d]; PS_ingen = CX_ingen[d]
    PS_awaitres = CX_awaitres[d]; PS_infn = CX_infn[d]; PS_nt = CX_nt[d]; PS_sp = CX_sp[d]
    PS_sc = CX_sc[d]; PS_inparam = CX_inparam[d]; PS_noargs = CX_noargs[d]
    PS_inloop = CX_inloop[d]; PS_insw = CX_insw[d]; PS_lblbase = CX_lblbase[d]
    PS_noin = CX_noin[d]; PS_cvd = CX_cvd[d]; PS_fn = CX_fn[d]; PS_fnkind_top = CX_top[d]
    PS_ci = CX_ci[d]; PS_cil = CX_cil[d]; PS_dup = CX_dup[d]; PS_forofvar = CX_forofvar[d]
    PS_nlbl = CX_nlbl[d]
    PS_ac = CX_ac[d]; PS_yc = CX_yc[d]; PS_awc = CX_awc[d]
}

function ps_fnnode(kind, isasync, isgen, name, spos,   n) {
    n = ps_node("fn")
    FN_kind[n] = kind; FN_name[n] = name; FN_bind[n] = name
    FN_async[n] = isasync; FN_gen[n] = isgen; FN_strict[n] = PS_strict
    FN_decl[n] = 0; FN_expr[n] = 0; FN_params[n] = 0; FN_simple[n] = 1; FN_pexprs[n] = 0
    FN_len[n] = 0; FN_body[n] = 0; FV_n[n] = 0; FF_n[n] = 0; FP_n[n] = 0
    FN_selfbind[n] = 0; FN_usesargs[n] = 0; FN_useseval[n] = 0; FN_usesthis[n] = 0
    FN_hoist[n] = 0; FN_default[n] = 0; FN_tla[n] = 0; FN_dyn[n] = 0; FN_paren[n] = 0
    PS_DL[n] = 0; PS_S[n] = spos; PS_E[n] = spos
    PS_clocnt++
    return n
}

# formal parameters.  Token is "(" ; consumes through ")".
function ps_params(n,   params, cnt, p, len, seenopt, i, hx, simple) {
    params = ps_node("params")
    FN_params[n] = params
    ps_expect("(")
    PS_inparam = 1
    ps_paramlist(params, ")")
    PS_inparam = 0
    ps_expect(")")
    ps_params_done(n, params)
}
function ps_paramlist(params, endp,   p) {
    while (!PS_err) {
        if (endp == ")" ? ps_is(")") : PS_t == "eof") break
        if (ps_is("...")) {
            lx_next()
            p = ps_node("rest", ps_bindtarget())
            ps_push(params, p)
            if (ps_is("=")) { ps_error("rest parameter may not have a default", PS_ln); return }
            if (endp == ")" ? !ps_is(")") : PS_t != "eof") { ps_error("rest parameter must be last", PS_ln); return }
            break
        }
        ps_push(params, ps_bindelem())
        if (endp == ")" ? !ps_is(")") : PS_t != "eof") { if (!ps_expect(",")) break }
    }
}
# declare parameter names, compute FN_simple / FN_len / FN_pexprs
function ps_params_done(n, params,   i, p, t, len, counting, k, nm) {
    PS_dup = 0
    len = 0; counting = 1
    for (i = 1; i <= PS_N[params]; i++) {
        p = PS_K[params, i]; t = PS_T[p]
        if (t != "id") FN_simple[n] = 0
        if (t == "default" || t == "rest") counting = 0
        if (counting) len++
        if (ps_hasexpr(p)) FN_pexprs[n] = 1
        ps_declpattern(p, "param")
    }
    FN_len[n] = len
    FN_dup[n] = PS_dup
    for (k = 1; k <= FP_n[n]; k++) delete PS_pnseen[FP_name[n, k]]
}

# function / method body "{ ... }" into FN_body; handles directives.
function ps_usestrict(n, line, octseen,   i, nm) {
    if (octseen) ps_error("octal escape sequence before 'use strict'", line)
    if (!FN_simple[n]) ps_error("'use strict' with non-simple parameter list", line)
    if (PS_strict) return
    PS_strict = 1; FN_strict[n] = 1
    if (FN_kind[n] == "function" || FN_kind[n] == "arrow") ps_chkfnname(n)
    for (i = 1; i <= FP_n[n]; i++) {
        nm = FP_name[n, i]
        if ((nm in PS_srsv) || nm == "eval" || nm == "arguments") ps_error("invalid parameter name '" nm "' in strict mode", line)
    }
}
# strict-mode validity of the function's own name
function ps_chkfnname(n,   nm) {
    nm = FN_name[n]
    if (nm == "" || FN_dyn[n]) return
    if (PS_strict && ((nm in PS_srsv) || nm == "eval" || nm == "arguments") && (FN_selfbind[n] || FN_decl[n])) ps_error("invalid function name '" nm "' in strict mode", PS_ln)
}

# After `function`/method head: params + body in a fresh context.
# common epilogue: duplicate parameter rules, scope pop, context restore
function ps_fnfinish(n,   kind, i, nm) {
    kind = FN_kind[n]
    FN_strict[n] = PS_strict
    if (FN_dup[n] && (PS_strict || !FN_simple[n] || kind != "function")) ps_error("duplicate parameter name", PS_ln)
    PS_DL[n] = sc_pop()
    ps_ctxpop()
}


# function declaration.  Token is `function`.  defname: allow anonymous (export default)
# register a function declaration in the current scope
function ps_declfunction(n, name, isasync, isgen,   s) {
    s = SC_cur
    if (SC_type[s] == "fn" && !(PS_module && SC_parent[s] == 0)) {
        sc_declfntop(name, n)
    } else {
        sc_decllex(!PS_strict && !isasync && !isgen && SC_type[s] != "fn" ? "bfn" : "function", name, n)
        if (SC_type[s] == "fn") { FF_node[PS_fn, ++FF_n[PS_fn]] = n }
        else if (!PS_strict && !isasync && !isgen) sc_addcand(name, n)
    }
}

# object literal / class method.  Returns fn node.  Token is "(".

# arrow function.  params = "params" node of converted patterns; token is "=>"
function ps_chkstrictname(nm) {
    if (PS_strict && ((nm in PS_srsv) || nm == "eval" || nm == "arguments")) ps_error("invalid parameter name '" nm "' in strict mode", PS_ln)
}

function ps_yield(   line, n, delegate, yarg) {
    line = PS_ln
    if (PS_inparam) { ps_error("yield expression in parameters", line); return 0 }
    lx_next()
    PS_yc++
    delegate = 0; yarg = 0
    if (!PS_nl) {
        if (ps_is("*")) { delegate = 1; lx_next(); yarg = ps_assign() }
        else if (!(PS_t == "eof" || (PS_t == "p" && (PS_v == ")" || PS_v == "]" || PS_v == "}" || PS_v == "," || PS_v == ";" || PS_v == ":")) || (PS_t == "id" && !PS_esc && (PS_v == "in" || PS_v == "of")))) yarg = ps_assign()
    }
    n = ps_node("yield", yarg, delegate)
    PS_L[n] = line
    return n
}

# ------------------------------------------------------------------ statements
function ps_module_top() { return PS_module && PS_fn == PS_root && SC_type[SC_cur] == "fn" }

# is `let` at the current token the start of a lexical declaration?
function ps_letdecl(ctx) {
    ps_peek()
    if (ctx == 0) {
        if (PK_t == "id") return !(PK_v == "in" || PK_v == "instanceof" || (PK_v == "of" && 0)) || PK_esc
        return PK_t == "p" && (PK_v == "[" || PK_v == "{")
    }
    if (PK_t == "p" && PK_v == "[") { ps_error("lexical declaration cannot appear in a single-statement context", PS_ln); return 0 }
    if ((PK_t == "id" && !PK_nl && !(PK_v == "in" || PK_v == "instanceof")) || (PK_t == "p" && PK_v == "{" && !PK_nl)) {
        ps_error("lexical declaration cannot appear in a single-statement context", PS_ln)
    }
    return 0
}

function ps_ifbody_function(   b, f, line) {
    line = PS_ln
    if (PS_strict) { ps_error("function declaration not allowed in statement position", line); return 0 }
    ps_peek()
    if (PK_t == "p" && PK_v == "*") { ps_error("generator declaration not allowed in statement position", line); return 0 }
    b = ps_node("block")
    sc_push("block")
    ps_push(b, ps_function_decl(0, PS_s, 0))
    PS_DL[b] = sc_pop()
    return b
}





function ps_return(   n, line, a) {
    line = PS_ln
    if (!PS_infn) { ps_error("'return' outside function", line); return 0 }
    lx_next()
    a = 0
    if (!ps_is(";") && !ps_is("}") && PS_t != "eof" && !PS_nl) a = ps_expr_in()
    ps_semi()
    n = ps_node("return", a); PS_L[n] = line
    return n
}
function ps_throw(   n, line, a) {
    line = PS_ln
    lx_next()
    if (PS_nl) { ps_error("line terminator after 'throw'", line); return 0 }
    a = ps_expr_in()
    ps_semi()
    n = ps_node("throw", a); PS_L[n] = line
    return n
}
function ps_breakcont(kw,   n, line, label, i, found) {
    line = PS_ln
    lx_next()
    label = ""
    if (PS_t == "id" && !PS_nl && !(PS_v in PS_rsv && !PS_esc)) {
        label = PS_v
        found = 0
        for (i = PS_lblbase + 1; i <= PS_nlbl; i++) {
            if (PS_lbl[i] == label) {
                found = 1
                if (kw == "continue" && PS_lbltype[i] != "loop") { ps_error("continue target is not an iteration statement", line); return 0 }
            }
        }
        if (!found) { ps_error("undefined label '" label "'", line); return 0 }
        lx_next()
    } else {
        if (kw == "continue" && !PS_inloop) { ps_error("'continue' outside loop", line); return 0 }
        if (kw == "break" && !PS_inloop && !PS_insw) { ps_error("'break' outside loop or switch", line); return 0 }
    }
    ps_semi()
    n = ps_node(kw, label); PS_L[n] = line
    return n
}

# ------------------------------------------------------------------ classes
function ps_privuse(name) {
    if (!PC_d) { if (!PS_evalpriv) ps_error("private name '#" name "' used outside a class", PS_ln); return }
    PC_un[PC_d, ++PC_nu[PC_d]] = name
}
function ps_privdecl(name, kind, isstatic,   old) {
    if (name == "constructor") { ps_error("'#constructor' is not a valid private name", PS_ln); return }
    if ((PC_d, name) in PC_kind) {
        old = PC_kind[PC_d, name]
        if (!((old == "get" && kind == "set") || (old == "set" && kind == "get")) || PC_st[PC_d, name] != isstatic) {
            ps_error("duplicate private name '#" name "'", PS_ln); return
        }
        PC_kind[PC_d, name] = "pair"
        return
    }
    PC_kind[PC_d, name] = kind; PC_st[PC_d, name] = isstatic
    PC_nm[PC_d, ++PC_nn[PC_d]] = name
}
function ps_privend(cls,   i, nm, outer) {
    outer = PC_d - 1
    for (i = 1; i <= PC_nu[PC_d]; i++) {
        nm = PC_un[PC_d, i]
        if ((PC_d, nm) in PC_kind) continue
        if (outer) PC_un[outer, ++PC_nu[outer]] = nm
        else if (!PS_evalpriv) ps_error("undeclared private name '#" nm "'", PS_ln)
    }
    for (i = 1; i <= PC_nn[PC_d]; i++) {
        nm = PC_nm[PC_d, i]
        CL_pn[cls, ++CL_np[cls]] = nm
        delete PC_kind[PC_d, nm]; delete PC_st[PC_d, nm]
    }
    PC_d--
}

# class definition.  Token is `class`.
function ps_field_init(spos,   n) {
    n = ps_fnnode("field", 0, 0, "", spos)
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = 0; PS_ingen = 0; PS_awaitres = PS_module
    PS_infn = 0; PS_nt = 1; PS_sp = 1; PS_sc = 0; PS_noargs = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl; PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    FN_params[n] = ps_node("params")
    FN_expr[n] = 1
    FN_body[n] = ps_assign()
    PS_E[n] = PS_pe
    ps_fnfinish(n)
    return n
}
function ps_static_block(   n, body, spos) {
    spos = PS_s
    n = ps_fnnode("static", 0, 0, "", spos)
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = 0; PS_ingen = 0; PS_awaitres = 1
    PS_infn = 0; PS_nt = 1; PS_sp = 1; PS_sc = 0; PS_noargs = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl; PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    FN_params[n] = ps_node("params")
    body = ps_node("body")
    FN_body[n] = body
    ps_expect("{")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(body, ps_stmtitem())
    PS_E[n] = PS_e
    ps_expect("}")
    PS_E[n] = PS_pe
    ps_fnfinish(n)
    return ps_node_cmem_block(n)
}
function ps_node_cmem_block(f,   m) {
    m = ps_node("cmem", "", f, "block", 0)
    CM_static[m] = 1; CM_priv[m] = ""
    return m
}

# ------------------------------------------------------------------ program / entry points
function ps_reset(   k) {
    sc_clearall()
    for (k in FV_has) delete FV_has[k]
    for (k in FV_isfn) delete FV_isfn[k]
    for (k in PS_pnseen) delete PS_pnseen[k]
    for (k in PC_kind) delete PC_kind[k]
    for (k in PC_st) delete PC_st[k]
    for (k in PS_ctorfn_seen) delete PS_ctorfn_seen[k]
    PC_d = 0; CX_d = 0
    PS_nn = 0; PS_err = ""; PS_errline = 1; PS_eoferr = 0
    PS_strict = 0; PS_inasync = 0; PS_ingen = 0; PS_awaitres = 0; PS_infn = 0
    PS_nt = 0; PS_sp = 0; PS_sc = 0; PS_inparam = 0; PS_noargs = 0
    PS_inloop = 0; PS_insw = 0; PS_nlbl = 0; PS_lblbase = 0
    PS_noin = 0; PS_cvd = 0; PS_ci = ""; PS_cil = 0
    PS_ac = 0; PS_yc = 0; PS_hastla = 0; PS_clocnt = 0; PS_dup = 0
    PS_forofvar = 0; PS_oct_seen = 0; PS_evalpriv = 0; PS_module = 0
    PS_sn = 0; PS_ad = 0; PS_pd = 0; PS_awc = 0
    PS_fn = 0; PS_fnkind_top = 0; PS_root = 0; PS_emptyblock = 0
}

# Parse a whole compilation unit.  goal: script | module | eval [strict] [fn] [method] [ctor] [field] [priv]
function js_parse(source, goal, realm,   g, n, i, mode, root) {
    if (!PS_inited) ps_initwords()
    ps_reset()
    n = split(goal, g, " ")
    mode = g[1]
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = source
    lx_init(source, mode == "module")
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    root = ps_program(mode, g, n)
    if (PS_err == "" && PS_t != "eof") ps_unexpected()
    if (PS_err != "") { ERRLINE = PS_errline; fail("SyntaxError", PS_err); return 0 }
    return cg_program(root)
}

function ps_program(mode, g, ng,   root, i, body, s, directives, raw, flag) {
    PS_module = (mode == "module")
    if (mode == "eval") {
        for (i = 2; i <= ng; i++) {
            flag = g[i]
            if (flag == "strict") PS_strict = 1
            else if (flag == "fn") PS_nt = 1
            else if (flag == "method") { PS_nt = 1; PS_sp = 1 }
            else if (flag == "ctor") { PS_nt = 1; PS_sp = 1; PS_sc = 1 }
            else if (flag == "field") { PS_nt = 1; PS_sp = 1; PS_noargs = 1 }
            else if (flag == "priv") PS_evalpriv = 1
        }
    }
    if (PS_module) { PS_strict = 1; PS_inasync = 1; PS_awaitres = 1 }
    root = ps_fnnode(mode, 0, 0, "", 1)
    PS_root = root; PS_fn = root; PS_fnparent[root] = 0; PS_fnkind_top = 1
    FN_params[root] = ps_node("params")
    body = ps_node("body")
    FN_body[root] = body
    if (PS_module) { MI_n[root] = 0; ME_n[root] = 0; MR_n[root] = 0 }
    sc_push("fn")
    directives = 1
    PS_oct_seen = 0
    while (PS_t != "eof" && !PS_err) {
        s = ps_stmtitem()
        ps_push(body, s)
        if (directives) {
            if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
                raw = PS_B[PS_A[s]]
                if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(root, PS_L[s], PS_oct_seen)
                else if (PS_C[PS_A[s]]) PS_oct_seen = 1
            } else directives = 0
        }
    }
    if (PS_module && !PS_err) module_early(root)
    FN_tla[root] = PS_hastla
    FN_strict[root] = PS_strict
    PS_E[root] = LX_len + 1
    PS_DL[root] = sc_pop()
    return root
}

# set up an enclosing dummy script context for dynamic function parsing
function ps_dyninit(kind,   root) {
    ps_reset()
    root = ps_fnnode("script", 0, 0, "", 1)
    PS_root = root; PS_fn = root; PS_fnparent[root] = 0
    sc_push("fn")
    return root
}
# validate params or body text of new Function() separately.  Returns "" or message.
function ps_dyncheck(kind, what, src,   n, isasync, isgen, s, directives, raw, ok) {
    ps_reset()
    isasync = (kind == "async" || kind == "asyncgenerator")
    isgen = (kind == "generator" || kind == "asyncgenerator")
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = src
    lx_init(src, 0)
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    PS_root = ps_fnnode("script", 0, 0, "", 1); PS_fn = PS_root; PS_fnparent[PS_root] = 0
    sc_push("fn")
    n = ps_fnnode("function", isasync, isgen, "anonymous", 1)
    FN_dyn[n] = 1
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = isasync; PS_ingen = isgen; PS_awaitres = 0
    PS_infn = 1; PS_nt = 1; PS_sp = 0; PS_sc = 0
    sc_push("fn")
    FN_params[n] = ps_node("params")
    FN_body[n] = ps_node("body")
    if (what == "params") {
        PS_inparam = 1
        ps_paramlist(FN_params[n], "eof")
        PS_inparam = 0
        ps_params_done(n, FN_params[n])
        if (PS_t != "eof") ps_unexpected()
    } else {
        directives = 1
        while (PS_t != "eof" && !PS_err) {
            s = ps_stmtitem()
            ps_push(FN_body[n], s)
            if (directives) {
                if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
                    raw = PS_B[PS_A[s]]
                    if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(n, PS_L[s], PS_oct_seen)
                } else directives = 0
            }
        }
    }
    if (PS_err == "") ps_fnfinish(n)
    return PS_err
}

# new Function(...) / GeneratorFunction etc.  Returns the function's unit id.
function js_parse_function(kind, params, body, realm,   prefix, full, msg, n, isasync) {
    if (!PS_inited) ps_initwords()
    isasync = (kind == "async" || kind == "asyncgenerator")
    prefix = (isasync ? "async " : "") "function" ((kind == "generator" || kind == "asyncgenerator") ? "*" : "")
    msg = ps_dyncheck(kind, "params", params)
    if (msg == "") msg = ps_dyncheck(kind, "body", body)
    if (msg != "") { ERRLINE = PS_errline; fail("SyntaxError", msg); return 0 }
    full = prefix " anonymous(" params "\n) {\n" body "\n}"
    ps_reset()
    PS_sid = ++PS_sidn
    SrcText[PS_sid] = full
    lx_init(full, 0)
    PS_eoferr = 0; PS_t = ""; PS_e = 1; PS_ln = 1
    lx_next()
    PS_root = ps_fnnode("script", 0, 0, "", 1); PS_fn = PS_root; PS_fnparent[PS_root] = 0
    sc_push("fn")
    if (isasync) { PS_pasync_start = PS_s; lx_next() }
    n = ps_function_expr(isasync)
    if (PS_err == "" && PS_t != "eof") ps_unexpected()
    if (PS_err != "") { ERRLINE = PS_errline; fail("SyntaxError", PS_err); return 0 }
    FN_dyn[n] = 1; FN_selfbind[n] = 0; FN_name[n] = "anonymous"
    return cg_program(n)
}

function js_source(u) { return substr(SrcText[SrcId[u]], SrcPos[u], SrcLen[u]) }

# ------------------------------------------------------------------ expressions (hot path)
# mawk's evaluation stack is 1024 cells shared by ALL active frames, one cell per
# formal parameter (locals included).  Functions on the recursion path therefore keep
# few locals: state that must survive a recursive call lives in node fields, in
# depth-indexed arrays (AD_*, PD_*), or on the PS_sk save stack.
function ps_expr(   n) {
    n = ps_assign()
    if (PS_t == "p" && PS_v == ",") return ps_expr_seq(n)
    return n
}
function ps_expr_seq(n,   s) {
    s = ps_node("seq"); ps_push(s, n)
    while (PS_t == "p" && PS_v == "," && !PS_err) { lx_next(); ps_push(s, ps_assign()) }
    return s
}
function ps_expr_in(   n) {
    PS_sk[++PS_sn] = PS_noin; PS_noin = 0
    n = ps_expr()
    PS_noin = PS_sk[PS_sn--]
    return n
}
function ps_assign_in(   n) {
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd; PS_noin = 0; PS_cvd = 0
    n = ps_assign()
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    return n
}

function ps_assign() {
    if (PS_t == "id" && PS_v == "yield" && !PS_esc && PS_ingen) return ps_yield()
    PS_ad++
    AD_ci[PS_ad] = PS_ci; AD_cil[PS_ad] = PS_cil; AD_sp[PS_ad] = PS_s; AD_ln[PS_ad] = PS_ln
    PS_ci = ""
    AD_n[PS_ad] = ps_binary(0)
    if (PS_t == "p" && PS_v == "?" && !PS_err && !ps_isarrow(AD_n[PS_ad])) AD_n[PS_ad] = ps_cond_tail(AD_n[PS_ad])
    AD_n[PS_ad] = ps_assign_fin(AD_n[PS_ad], PS_ad)
    PS_ad--
    return AD_n[PS_ad+1]
}
function ps_iscalltarget(n,   e) {
    e = n
    while (PS_T[e] == "paren" || PS_T[e] == "chain") e = PS_A[e]
    return PS_T[e] == "call"
}
function ps_assign_fin(n, d,   t, a, op) {
    t = PS_T[n]
    if (ps_isarrow(n)) { PS_ci = AD_ci[d]; PS_cil = AD_cil[d]; return n }
    if (PS_ci != "" && t != "arr" && t != "obj") ps_error(PS_ci, PS_cil)
    if (PS_t == "p" && !PS_err) {
        op = PS_v
        if (op == "=>" && t == "id" && !PS_nl) {
            PS_ci = AD_ci[d]; PS_cil = AD_cil[d]
            return ps_arrow_from_id(n, 0, AD_sp[d], AD_ln[d])
        }
        if (ps_isassignop(op)) {
            if (op == "=" && (t == "arr" || t == "obj")) {
                if (!ps_topattern(n, 0)) { ps_error("invalid destructuring assignment target", AD_ln[d]); return n }
                PS_ci = ""
            } else if ((op == "&&=" || op == "||=" || op == "??=") && ps_iscalltarget(n)) {
                ps_error("invalid assignment target", AD_ln[d]); return n
            } else if (!ps_simpletarget(n)) { ps_error("invalid assignment target", AD_ln[d]); return n }
            if (PS_ci != "") ps_error(PS_ci, PS_cil)
            a = ps_node("assign", op, n, 0)
            PS_L[a] = AD_ln[d]
            lx_next()
            PS_sk[++PS_sn] = PS_cvd; PS_cvd = 0
            PS_C[a] = ps_assign()
            PS_cvd = PS_sk[PS_sn--]
            if (t == "id" && (op == "=" || op == "&&=" || op == "||=" || op == "??=")) ps_setname(PS_C[a], PS_A[n])
            PS_ci = AD_ci[d]; PS_cil = AD_cil[d]
            return a
        }
    }
    if (PS_ci != "") {
        if (PS_cvd == 0) ps_error(PS_ci, PS_cil)
        else if (AD_ci[d] != "") { PS_ci = AD_ci[d]; PS_cil = AD_cil[d] }
    } else { PS_ci = AD_ci[d]; PS_cil = AD_cil[d] }
    return n
}

function ps_cond_tail(c,   n) {
    n = ps_node("cond", c, 0, 0)
    lx_next()
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd = 0; PS_noin = 0
    PS_B[n] = ps_assign()
    PS_noin = PS_sk[PS_sn]
    ps_expect(":")
    PS_C[n] = ps_assign()
    PS_noin = PS_sk[PS_sn]; PS_cvd = PS_sk[PS_sn - 1]; PS_sn -= 2
    return n
}

function ps_binary(minprec) {
    PS_bd++
    if (PS_t == "priv") {
        if (minprec > 8) { ps_unexpected(); PS_bd--; return 0 }
        BD_l[PS_bd] = ps_node("privin", PS_v, 0)
        ps_privuse(PS_v)
        lx_next()
        if (!ps_isid("in") || PS_noin) { ps_unexpected(); PS_bd--; return BD_l[PS_bd+1] }
        lx_next()
        PS_B[BD_l[PS_bd]] = ps_binary(9)
        if (ps_isarrow(PS_B[BD_l[PS_bd]])) { ps_error("unexpected arrow function after 'in'", PS_ln); PS_bd--; return BD_l[PS_bd+1] }
    } else BD_l[PS_bd] = ps_unary()
    while (!PS_err && !ps_isarrow(BD_l[PS_bd])) {
        BD_p[PS_bd] = ps_binprec()
        if (BD_p[PS_bd] == 0 || BD_p[PS_bd] < minprec) break
        if (BD_p[PS_bd] == 12) {
            if (PS_T[BD_l[PS_bd]] == "unary" || PS_T[BD_l[PS_bd]] == "await") { ps_error("unary operator before '**'", PS_ln); PS_bd--; return BD_l[PS_bd+1] }
            if (PS_T[BD_l[PS_bd]] == "privin") break
        }
        BD_n[PS_bd] = ps_node("bin", PS_v, BD_l[PS_bd], 0)
        if (PS_v == "??" || PS_v == "||" || PS_v == "&&") PS_T[BD_n[PS_bd]] = "logic"
        lx_next()
        PS_C[BD_n[PS_bd]] = ps_binary(BD_p[PS_bd] == 12 ? BD_p[PS_bd] : BD_p[PS_bd] + 1)
        if (PS_T[BD_n[PS_bd]] == "logic") ps_chklogic(BD_n[PS_bd])
        BD_l[PS_bd] = BD_n[PS_bd]
    }
    PS_bd--
    return BD_l[PS_bd+1]
}
function ps_chklogic(n) {
    if (PS_A[n] == "??") {
        if (ps_islog(PS_B[n], "||") || ps_islog(PS_B[n], "&&") || ps_islog(PS_C[n], "||") || ps_islog(PS_C[n], "&&")) ps_error("cannot mix '??' with '||' or '&&'", PS_ln)
    } else if (ps_islog(PS_B[n], "??") || ps_islog(PS_C[n], "??")) ps_error("cannot mix '??' with '||' or '&&'", PS_ln)
}

function ps_unary(   n) {
    if (PS_t == "p") {
        if (PS_v == "!" || PS_v == "~" || PS_v == "+" || PS_v == "-") {
            n = ps_node("unary", PS_v, 0); lx_next(); PS_B[n] = ps_unary()
            return n
        }
        if (PS_v == "++" || PS_v == "--") {
            n = ps_node("update", PS_v, 1, 0); lx_next(); PS_C[n] = ps_unary()
            if (!ps_simpletarget(PS_C[n])) ps_error("invalid update target", PS_L[n])
            return n
        }
    } else if (PS_t == "id" && !PS_esc) {
        if (PS_v == "typeof" || PS_v == "void" || PS_v == "delete") {
            n = ps_node("unary", PS_v, 0); lx_next(); PS_B[n] = ps_unary()
            if (PS_A[n] == "delete") ps_chkdelete(PS_B[n], PS_L[n])
            return n
        }
        if (PS_v == "await" && PS_inasync) return ps_await()
    }
    if (PS_t == "id" && PS_v == "new" && !PS_esc) n = ps_new()
    else n = ps_primary()
    if (ps_isarrow(n)) return n
    n = ps_suffix(n, 1)
    if (PS_t == "p" && (PS_v == "++" || PS_v == "--") && !PS_nl && !PS_err && !ps_isarrow(n)) return ps_postfix_tail(n)
    return n
}
function ps_chkdelete(a, line) {
    if (PS_strict && ps_isidref(a)) ps_error("delete of an unqualified identifier in strict mode", line)
    if (ps_isprivmember(a)) ps_error("delete of a private field", line)
}
function ps_postfix_tail(n,   u) {
    if (!ps_simpletarget(n)) { ps_error("invalid update target", PS_ln); return n }
    u = ps_node("update", PS_v, 0, n)
    lx_next()
    return u
}
function ps_await(   n) {
    if (PS_inparam) { ps_error("await in parameters", PS_ln); return 0 }
    n = ps_node("await", 0)
    lx_next(); PS_ac++
    if (PS_fnkind_top) PS_hastla = 1
    PS_A[n] = ps_unary()
    return n
}

function ps_lhs(   n) {
    if (PS_t == "id" && PS_v == "new" && !PS_esc) n = ps_new()
    else n = ps_primary()
    if (ps_isarrow(n)) return n
    return ps_suffix(n, 1)
}

function ps_new(   n) {
    n = ps_node("new", 0)
    lx_next()
    if (ps_is(".")) {
        lx_next()
        if (!ps_isid("target")) { ps_error("expected 'target'", PS_ln); return 0 }
        if (!PS_nt) { ps_error("new.target outside function", PS_L[n]); return 0 }
        lx_next()
        PS_T[n] = "newtarget"
        return n
    }
    if (PS_t == "id" && PS_v == "new" && !PS_esc) PS_A[n] = ps_new()
    else PS_A[n] = ps_primary()
    if (PS_T[PS_A[n]] == "import" || PS_T[PS_A[n]] == "supercall") { ps_error("invalid new expression", PS_L[n]); return n }
    PS_A[n] = ps_suffix(PS_A[n], 0)
    if (ps_is("(")) ps_args(n)
    return n
}

function ps_args(n) {
    ps_expect("(")
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd = 0; PS_noin = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) { lx_next(); ps_push(n, ps_node("spread", ps_assign())) }
        else ps_push(n, ps_assign())
        if (!ps_is(")")) { if (!ps_expect(",")) break }
    }
    PS_noin = PS_sk[PS_sn--]; PS_cvd = PS_sk[PS_sn--]
    ps_expect(")")
}

function ps_suffix(n, allowcall,   c, opt) {
    opt = 0
    while (!PS_err) {
        if (PS_t == "p") {
            if (PS_v == ".") { lx_next(); n = ps_member_name(n, 0); continue }
            if (PS_v == "?.") {
                if (!allowcall) { ps_error("optional chain in new expression", PS_ln); return n }
                opt = 1
                lx_next()
                if (ps_is("(")) { c = ps_node("call", n, 0, 0, 1); ps_args(c); n = c }
                else if (ps_is("[")) {
                    c = ps_node("member", n, 0, "computed", 1); lx_next()
                    PS_B[c] = ps_expr_in(); ps_expect("]"); n = c
                } else if (PS_t == "tpl") { ps_error("template in optional chain", PS_ln); return n }
                else n = ps_member_name(n, 1)
                continue
            }
            if (PS_v == "[") {
                c = ps_node("member", n, 0, "computed", 0); lx_next()
                PS_B[c] = ps_expr_in(); ps_expect("]"); n = c
                continue
            }
            if (PS_v == "(" && allowcall) {
                c = ps_node("call", n, 0, 0, 0)
                ps_args(c)
                if (PS_T[n] == "id" && PS_A[n] == "eval") ps_noteeval()
                n = c
                continue
            }
        } else if (PS_t == "tpl") {
            if (opt) { ps_error("template in optional chain", PS_ln); return n }
            c = ps_node("ttpl", n, 0)
            PS_B[c] = ps_template(1)
            n = c
            continue
        }
        break
    }
    if (opt) return ps_node("chain", n)
    return n
}

function ps_template(tagged,   n) {
    n = ps_node("tpl")
    while (!PS_err) {
        if (PS_t != "tpl") { ps_unexpected(); return n }
        PS_Q[n, PS_N[n]] = PS_v; PS_QV[n, PS_N[n]] = PS_cok; PS_QR[n, PS_N[n]] = PS_raw
        if (!PS_cok && !tagged) ps_error("invalid escape sequence in template", PS_ln)
        if (PS_tail) { lx_next(); break }
        lx_next()
        ps_push(n, ps_expr_in())
        if (!ps_is("}")) { ps_expect("}"); break }
        lx_rescan_template()
    }
    return n
}

function ps_primary() {
    if (PS_t == "id") return ps_primary_id()
    if (PS_t == "p") {
        if (PS_v == "@") return ps_decorated_class(0, 0)
        if (PS_v == "(") return ps_paren()
        if (PS_v == "[") return ps_array()
        if (PS_v == "{") return ps_object()
        if (PS_v == "/" || PS_v == "/=") return ps_regex()
    } else if (PS_t == "tpl") return ps_template(0)
    return ps_literal()
}
function ps_literal(   n) {
    if (PS_t == "num") {
        if (PS_oct && PS_strict) { ps_error("legacy octal literal in strict mode", PS_ln); return 0 }
        n = ps_node("num", PS_v, PS_k); lx_next(); return n
    }
    if (PS_t == "big") { n = ps_node("big", PS_v, PS_k); lx_next(); return n }
    if (PS_t == "str") {
        if (PS_oct && PS_strict) { ps_error("octal escape in strict mode string", PS_ln); return 0 }
        n = ps_node("str", PS_v, substr(LX_src, PS_s, PS_e - PS_s), PS_oct); lx_next(); return n
    }
    ps_unexpected()
    return 0
}
function ps_regex(   n) {
    lx_rescan_regex()
    if (PS_t != "re") return 0
    n = ps_node("re", PS_v, PS_f)
    ps_checkregex(PS_v, PS_f, PS_ln)
    lx_next()
    return n
}
function ps_primary_id() {
    if (!PS_esc) {
        if (PS_v == "this") { lx_next(); ps_fusethis(); return ps_node("this") }
        if (PS_v == "null") { lx_next(); return ps_node("null") }
        if (PS_v == "true") { lx_next(); return ps_node("true") }
        if (PS_v == "false") { lx_next(); return ps_node("false") }
        if (PS_v == "function") return ps_function_expr(0)
        if (PS_v == "class") return ps_class(0, 0)
        if (PS_v == "super") return ps_super()
        if (PS_v == "import") return ps_import_expr()
        if (PS_v == "async") { PS_pidn = ps_primary_async(); if (PS_pidn) return PS_pidn }
    }
    return ps_idref()
}
function ps_idref(   n) {
    if (!ps_chkid(PS_v, PS_esc, "ref")) return 0
    if (PS_v == "arguments") ps_usesargs()
    n = ps_node("id", PS_v)
    lx_next()
    return n
}
# `async` at expression start: function / arrow / call-or-arrow; 0 means plain identifier
function ps_primary_async() {
    ps_peek()
    if (PK_t == "id" && PK_v == "function" && !PK_esc && !PK_nl) { PS_pasync_start = PS_s; lx_next(); return ps_function_expr(1) }
    if (PK_t == "id" && !PK_nl) return ps_async_arrow_id()
    if (PK_t == "p" && PK_v == "(" && !PK_nl) return ps_async_call()
    return 0
}

function ps_paren() {
    PS_pd++
    PD_ln[PS_pd] = PS_ln; PD_sp[PS_pd] = PS_s; PD_ac[PS_pd] = PS_ac; PD_yc[PS_pd] = PS_yc; PD_tr[PS_pd] = 0; PD_hr[PS_pd] = 0
    lx_next()
    PD_lst[PS_pd] = ps_node("seq")
    PS_sk[++PS_sn] = PS_cvd; PS_sk[++PS_sn] = PS_noin
    PS_cvd++; PS_noin = 0
    while (!ps_is(")") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            ps_push(PD_lst[PS_pd], ps_node("spread", ps_bindtarget()))
            PD_hr[PS_pd] = 1
            if (!ps_is(")")) ps_error("rest parameter must be last", PS_ln)
            break
        }
        ps_push(PD_lst[PS_pd], ps_assign())
        if (ps_is(",")) { lx_next(); if (ps_is(")")) PD_tr[PS_pd] = 1 } else break
    }
    PS_noin = PS_sk[PS_sn--]; PS_cvd = PS_sk[PS_sn--]
    ps_expect(")")
    PD_lst[PS_pd] = ps_paren_end(PS_pd, PD_lst[PS_pd])
    PS_pd--
    return PD_lst[PS_pd+1]
}
function ps_paren_end(d, lst,   n, e) {
    if (PS_err) return lst
    if (ps_is("=>") && !PS_nl) {
        if (PS_ac != PD_ac[d] || PS_yc != PD_yc[d]) { ps_error("await/yield expression in arrow parameters", PD_ln[d]); return lst }
        PS_ci = ""
        n = ps_params_from_list(lst, PD_ln[d])
        if (PS_err) return lst
        return ps_arrow(n, 0, PD_sp[d], PD_ln[d])
    }
    if (PS_N[lst] == 0 || PD_hr[d] || PD_tr[d]) { ps_error("unexpected token ')'", PD_ln[d]); return lst }
    if (PS_ci != "") { ps_error(PS_ci, PS_cil); return lst }
    e = (PS_N[lst] == 1) ? PS_K[lst, 1] : lst
    n = ps_node("paren", e)
    PS_L[n] = PD_ln[d]
    return n
}
# cover list (paren items / async call arguments) -> "params" node of binding patterns
function ps_params_from_list(lst, line,   i, e, params, cnt) {
    params = ps_node("params")
    cnt = PS_N[lst]
    for (i = 1; i <= cnt; i++) {
        e = PS_K[lst, i]
        if (PS_T[e] == "spread" || PS_T[e] == "rest") {
            if (i < cnt || AC_trail[lst]) { ps_error("rest parameter must be last", line); return params }
            PS_T[e] = "rest"
            if (!ps_toarg(PS_A[e], 1)) { ps_error("invalid arrow function parameter", line); return params }
        } else if (!ps_toelem(e, 1)) { ps_error("invalid arrow function parameter", line); return params }
        ps_push(params, e)
    }
    return params
}

function ps_array(   n) {
    n = ps_node("arr")
    lx_next()
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd
    PS_noin = 0; PS_cvd++
    while (!ps_is("]") && !PS_err) {
        if (ps_is(",")) { lx_next(); ps_push(n, ps_node("hole")); continue }
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("spread", ps_assign()))
            if (ps_is(",")) PS_D[n] = 1
        } else ps_push(n, ps_assign())
        if (!ps_is("]")) { if (!ps_expect(",")) break }
    }
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    ps_expect("]")
    return n
}

function ps_object(   n, p) {
    n = ps_node("obj")
    OB_proto[n] = 0
    lx_next()
    PS_sk[++PS_sn] = PS_noin; PS_sk[++PS_sn] = PS_cvd
    PS_noin = 0; PS_cvd++
    while (!ps_is("}") && !PS_err) {
        p = ps_objprop()
        if (PS_C[p] == "proto") {
            if (OB_proto[n] && PS_ci == "") { PS_ci = "duplicate __proto__ property"; PS_cil = PS_ln }
            OB_proto[n] = 1
        } else if (PS_C[p] == "spread" && ps_is(",")) PS_D[n] = 1
        ps_push(n, p)
        if (!ps_is("}")) { if (!ps_expect(",")) break }
    }
    PS_cvd = PS_sk[PS_sn--]; PS_noin = PS_sk[PS_sn--]
    ps_expect("}")
    return n
}

# property key; sets PS_pk (UTF-16 hex), PS_pkc (computed node), PS_pkt, PS_pkname
function ps_propkey(   c) {
    PS_pkc = 0; PS_pk = ""
    if (PS_t == "id") { PS_pkt = "name"; PS_pk = utf16(PS_v); PS_pkname = PS_v; PS_pkesc = PS_esc; lx_next(); return 1 }
    if (PS_t == "str") {
        if (PS_oct && PS_strict) { ps_error("octal escape in strict mode string", PS_ln); return 0 }
        PS_pkt = "str"; PS_pk = PS_v; PS_pkname = utf8(PS_v); lx_next(); return 1
    }
    if (PS_t == "num" || PS_t == "big") {
        if (PS_oct && PS_strict) { ps_error("legacy octal literal in strict mode", PS_ln); return 0 }
        PS_pkt = "num"; PS_pk = ps_numkey(PS_t, PS_v, PS_k); PS_pkname = utf8(PS_pk); lx_next(); return 1
    }
    if (ps_is("[")) {
        lx_next()
        c = ps_assign_in()
        ps_expect("]")
        PS_pkt = "computed"; PS_pkc = c; PS_pk = ""; PS_pkname = ""
        return 1
    }
    if (PS_t == "priv") { PS_pkt = "priv"; PS_pkname = PS_v; PS_pk = utf16(PS_v); lx_next(); return 1 }
    ps_unexpected()
    return 0
}

# object literal property: node "prop": A=key hex, B=value, C=kind, D=computed key
function ps_objprop(   p) {
    p = ps_node("prop", "", 0, "init", 0)
    OP_async[p] = 0; OP_gen[p] = 0; OP_ms[p] = PS_s
    if (ps_is("...")) { lx_next(); PS_C[p] = "spread"; PS_B[p] = ps_assign(); return p }
    ps_objmods(p)
    if (PS_err) return p
    ps_propkey()
    if (PS_err) return p
    PS_A[p] = PS_pk; PS_D[p] = PS_pkc
    OP_kt[p] = PS_pkt; OP_name[p] = PS_pkname; OP_esc[p] = PS_pkesc
    return ps_objprop_val(p)
}
function ps_objmods(p,   mod) {
    if (PS_t == "id" && !PS_esc && (PS_v == "get" || PS_v == "set" || PS_v == "async")) {
        mod = PS_v
        ps_peek()
        if (!(PK_t == "p" && (PK_v == "," || PK_v == ":" || PK_v == "(" || PK_v == "}" || PK_v == "=")) && !(mod == "async" && PK_nl)) {
            lx_next()
            if (mod == "async") OP_async[p] = 1
            else PS_C[p] = mod
        }
    }
    if (ps_is("*")) {
        if (PS_C[p] == "get" || PS_C[p] == "set") {
            ps_error("unexpected token '*'", PS_ln)
            return
        }
        lx_next(); OP_gen[p] = 1
    }
}
function ps_objprop_val(p,   v, f) {
    if (OP_kt[p] == "priv") { ps_error("private name in object literal", PS_ln); return p }
    if (PS_C[p] == "get" || PS_C[p] == "set" || OP_async[p] || OP_gen[p] || ps_is("(")) {
        if (PS_C[p] == "init") PS_C[p] = "method"
        PS_mstart = OP_ms[p]
        PS_B[p] = ps_method(PS_C[p], OP_async[p], OP_gen[p], PS_A[p], PS_D[p])
        return p
    }
    if (ps_is(":")) {
        lx_next()
        PS_B[p] = ps_assign()
        if ((OP_kt[p] == "str" || OP_kt[p] == "name") && PS_A[p] == PS_protohex) PS_C[p] = "proto"
        else if (OP_kt[p] != "computed") ps_setname(PS_B[p], OP_name[p])
        return p
    }
    if (OP_kt[p] != "name") { ps_unexpected(); return p }
    if (!ps_chkid(OP_name[p], OP_esc[p], "ref")) return p
    if (OP_name[p] == "arguments") ps_usesargs()
    v = ps_node("id", OP_name[p])
    if (ps_is("=")) {
        lx_next()
        f = ps_assign_in()
        ps_setname(f, OP_name[p])
        if (PS_ci == "") { PS_ci = "invalid shorthand property initializer"; PS_cil = PS_L[p] }
        PS_B[p] = ps_node("default", v, f); PS_C[p] = "shortinit"
    } else { PS_B[p] = v; PS_C[p] = "short" }
    return p
}

# ------------------------------------------------------------------ functions (slim frames)
function ps_function_expr(isasync,   n) {
    n = ps_fe_head(isasync)
    if (!n) return 0
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    ps_chkfnname(n)
    return n
}
function ps_fe_head(isasync,   spos, line, isgen, name, esc, g0, a0, w0, n) {
    spos = isasync ? PS_pasync_start : PS_s
    line = PS_ln
    lx_next()
    isgen = 0
    if (ps_is("*")) { isgen = 1; lx_next() }
    name = ""
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        g0 = PS_ingen; a0 = PS_inasync; w0 = PS_awaitres
        PS_ingen = isgen; PS_inasync = isasync; PS_awaitres = PS_module
        if (!ps_chkid(name, esc, "bind")) { PS_ingen = g0; PS_inasync = a0; PS_awaitres = w0; return 0 }
        PS_ingen = g0; PS_inasync = a0; PS_awaitres = w0
        lx_next()
    }
    n = ps_fnnode("function", isasync, isgen, name, spos)
    FN_selfbind[n] = (name != "")
    PS_L[n] = line
    return n
}

function ps_function_decl(isasync, spos, defname,   n) {
    n = ps_fd_head(isasync, spos, defname)
    if (!n) return 0
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    ps_chkfnname(n)
    return n
}
function ps_fd_head(isasync, spos, defname,   n, line, name, esc, isgen) {
    line = PS_ln
    lx_next()
    isgen = 0
    if (ps_is("*")) { isgen = 1; lx_next() }
    name = ""
    if (PS_t == "id") {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) return 0
        lx_next()
    } else if (!defname) { ps_unexpected(); return 0 }
    n = ps_fnnode("function", isasync, isgen, name, spos)
    PS_L[n] = line
    FN_decl[n] = 1
    if (name == "") { FN_name[n] = "default"; FN_bind[n] = "*default*" }
    ps_declfunction(n, name == "" ? "*default*" : name, isasync, isgen)
    return n
}

# object literal / class method.  Returns fn node.  Token is "(".
function ps_method(kind, isasync, isgen, keyhex, computed,   n) {
    n = ps_fnnode(kind, isasync, isgen, computed ? "" : utf8(keyhex), PS_mstart)
    PS_L[n] = PS_ln
    ps_fnenter(n); ps_params(n); ps_fnchecks(n); ps_funcbody(n); ps_fnfinish(n)
    return n
}
function ps_fnenter(n,   kind) {
    kind = FN_kind[n]
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = FN_async[n]; PS_ingen = FN_gen[n]
    PS_awaitres = PS_module
    PS_infn = 1; PS_nt = 1
    PS_sp = (kind != "function")
    PS_sc = (kind == "derived")
    PS_noargs = 0; PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl
    PS_noin = 0; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
}
function ps_fnchecks(n,   kind) {
    kind = FN_kind[n]
    if (kind == "get" && PS_N[FN_params[n]] != 0) ps_error("getter must not have parameters", PS_ln)
    if (kind == "set" && (PS_N[FN_params[n]] != 1 || PS_T[PS_K[FN_params[n], 1]] == "rest")) ps_error("setter must have exactly one parameter", PS_ln)
}

# "{ ... }" function body with directive prologue
function ps_funcbody(n) {
    ps_expect("{")
    FN_body[n] = ps_node("body")
    PS_dirs = 1; PS_oct_seen = 0
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        PS_fbs = ps_statement(0)
        ps_push(FN_body[n], PS_fbs)
        if (PS_dirs) ps_dircheck(PS_fbs, n)
    }
    ps_expect("}")
    PS_E[n] = PS_pe
}
function ps_dircheck(s, n,   raw) {
    if (PS_T[s] == "expr" && PS_T[PS_A[s]] == "str") {
        raw = PS_B[PS_A[s]]
        if (raw == "\"use strict\"" || raw == "'use strict'") ps_usestrict(n, PS_L[s], PS_oct_seen)
        else if (PS_C[PS_A[s]]) PS_oct_seen = 1
    } else PS_dirs = 0
}

function ps_arrow(params, isasync, spos, line,   n) {
    if (PS_nl) { ps_error("line terminator before '=>'", line); return params }
    lx_next()
    n = ps_arrow_enter(params, isasync, spos, line)
    ps_arrow_body(n)
    return n
}
function ps_arrow_enter(params, isasync, spos, line,   n) {
    n = ps_fnnode("arrow", isasync, 0, "", spos)
    PS_L[n] = line
    FN_params[n] = params
    ps_ctxpush()
    PS_fnparent[n] = PS_fn; PS_fn = n
    PS_inasync = isasync; PS_ingen = 0
    PS_awaitres = PS_module
    PS_infn = 1
    PS_inloop = 0; PS_insw = 0; PS_lblbase = PS_nlbl
    PS_noin = CX_noin[CX_d]; PS_cvd = 0; PS_fnkind_top = 0; PS_ci = ""
    sc_push("fn")
    ps_params_done(n, params)
    return n
}
function ps_arrow_body(n,   i) {
    if (ps_is("{")) ps_funcbody(n)
    else {
        FN_expr[n] = 1
        FN_body[n] = ps_assign()
        PS_E[n] = PS_pe
    }
    for (i = 1; i <= FP_n[n]; i++) ps_chkstrictname(FP_name[n, i])
    ps_fnfinish(n)
}

function ps_async_call(   sp, line, call, ac0, yc0, awc0, i, e) {
    sp = PS_s; line = PS_ln
    call = ps_node("call", ps_node("id", "async"), 0, 0, 0)
    lx_next()
    ac0 = PS_ac; yc0 = PS_yc; awc0 = PS_awc
    PS_sk[++PS_sn] = PS_cvd; PS_cvd++
    ps_args_cover(call)
    PS_cvd = PS_sk[PS_sn--]
    if (PS_err) return call
    if (ps_is("=>") && !PS_nl) {
        if (PS_ac != ac0 || PS_yc != yc0 || PS_awc != awc0) { ps_error("await/yield in async arrow parameters", line); return call }
        PS_ci = ""
        e = ps_params_from_list(call, line)
        if (PS_err) return call
        return ps_arrow(e, 1, sp, line)
    }
    if (PS_ci != "") ps_error(PS_ci, PS_cil)
    return call
}

# ------------------------------------------------------------------ binding patterns (slim)
function ps_bindelem(   t, d) {
    t = ps_bindtarget()
    if (!ps_is("=")) return t
    d = ps_node("default", t, 0)
    lx_next()
    PS_B[d] = ps_assign_in()
    if (PS_T[t] == "id") ps_setname(PS_B[d], PS_A[t])
    return d
}
function ps_bind_array(   n) {
    lx_next()
    n = ps_node("arrpat")
    while (!ps_is("]") && !PS_err) {
        if (ps_is(",")) { lx_next(); ps_push(n, ps_node("hole")); continue }
        if (ps_is("...")) {
            lx_next()
            ps_push(n, ps_node("rest", ps_bindtarget()))
            if (!ps_is("]")) { ps_error("rest element must be last", PS_ln); return n }
            break
        }
        ps_push(n, ps_bindelem())
        if (!ps_is("]")) { if (!ps_expect(",")) break }
    }
    ps_expect("]")
    return n
}
function ps_bind_object(   n, p) {
    lx_next()
    n = ps_node("objpat")
    while (!ps_is("}") && !PS_err) {
        if (ps_is("...")) {
            lx_next()
            if (PS_t != "id") { ps_unexpected(); return n }
            ps_push(n, ps_node("rest", ps_bindtarget()))
            if (!ps_is("}")) { ps_error("rest element must be last", PS_ln); return n }
            break
        }
        p = ps_node("pprop", "", 0, 0, 0)
        ps_propkey()
        if (PS_err) return n
        PS_A[p] = PS_pk; PS_D[p] = PS_pkc
        ps_bind_prop(p, PS_pkt, PS_pkname, PS_pkesc)
        ps_push(n, p)
        if (!ps_is("}")) { if (!ps_expect(",")) break }
    }
    ps_expect("}")
    return n
}
function ps_bind_prop(p, kt, kname, kesc,   t, v) {
    if (kt == "priv") { ps_unexpected(); return }
    if (ps_is(":")) { lx_next(); PS_B[p] = ps_bindelem(); return }
    if (kt != "name") { ps_unexpected(); return }
    if (!ps_chkid(kname, kesc, "bind")) return
    t = ps_node("id", kname)
    if (ps_is("=")) {
        lx_next()
        v = ps_assign_in()
        ps_setname(v, kname)
        t = ps_node("default", t, v)
    }
    PS_B[p] = t
}

# ------------------------------------------------------------------ statements (slim)
function ps_stmtitem() { return ps_statement(0) }

# ctx: 0 statement-list item  1 sub-statement  2 if-body  3 label body (declaration ok)
function ps_statement(ctx,   v, n) {
    if (PS_t == "p") {
        if (PS_v == "@") {
            if (ctx != 0) { ps_error("class declaration not allowed in statement position", PS_ln); return 0 }
            return ps_decorated_class(1, 0)
        }
        if (PS_v == "{") return ps_block()
        if (PS_v == ";") { lx_next(); return ps_node("empty") }
    } else if (PS_t == "id" && !PS_esc) {
        v = PS_v
        if (v == "var") return ps_vardecl_stmt("var")
        if (v == "if") return ps_if()
        if (v == "for") return ps_for()
        if (v == "while") return ps_while()
        if (v == "do") return ps_dowhile()
        if (v == "return") return ps_return()
        if (v == "break" || v == "continue") return ps_breakcont(v)
        if (v == "throw") return ps_throw()
        if (v == "try") return ps_try()
        if (v == "switch") return ps_switch()
        if (v == "with") return ps_with()
        if (v == "debugger") { lx_next(); ps_semi(); return ps_node("empty") }
        if (v == "function") {
            if (ctx == 1) { ps_error("function declaration not allowed in statement position", PS_ln); return 0 }
            if (ctx == 2) return ps_ifbody_function()
            if (ctx == 3 && PS_strict) { ps_error("labelled function declaration in strict mode", PS_ln); return 0 }
            ps_peek()
            if (ctx == 3 && PK_t == "p" && PK_v == "*") { ps_error("labelled generator declaration", PS_ln); return 0 }
            return ps_function_decl(0, PS_s, 0)
        }
        if (v == "class") {
            if (ctx != 0) { ps_error("class declaration not allowed in statement position", PS_ln); return 0 }
            return ps_class(1, 0)
        }
        if (v == "const") {
            if (ctx != 0) { ps_error("lexical declaration not allowed in statement position", PS_ln); return 0 }
            return ps_vardecl_stmt("const")
        }
        if (v == "let") { if (ps_letdecl(ctx)) return ps_vardecl_stmt("let") }
        if ((v == "using" || v == "await") && ps_using_kind(0) != "") {
            if (ctx != 0 || SC_type[SC_cur] == "switch" || (SC_cur == 1 && !PS_module)) {
                ps_error("using declaration is not allowed here", PS_ln); return 0
            }
            return ps_using_stmt(ps_using_kind(0))
        }
        if (v == "async") {
            ps_peek()
            if (PK_t == "id" && PK_v == "function" && !PK_esc && !PK_nl) {
                if (ctx != 0) { ps_error("async function declaration not allowed in statement position", PS_ln); return 0 }
                PS_pasync_start = PS_s
                n = PS_s
                lx_next()
                return ps_function_decl(1, n, 0)
            }
        }
        if (v == "import") {
            ps_peek()
            if (!(PK_t == "p" && (PK_v == "(" || PK_v == "."))) {
                if (ctx != 0 || !ps_module_top()) { ps_error("import declaration only allowed at module top level", PS_ln); return 0 }
                return ps_import_decl()
            }
        }
        if (v == "export") {
            if (ctx != 0 || !ps_module_top()) { ps_error("export declaration only allowed at module top level", PS_ln); return 0 }
            return ps_export_decl()
        }
        if (v == "arguments" && PS_noargs) {
            ps_peek()
            if (PK_t == "p" && PK_v == ":") { lx_next(); return ps_labeled(v, ctx) }
        }
    }
    n = ps_assign()
    if (PS_t == "p" && PS_v == ",") n = ps_expr_seq(n)
    if (PS_err) return n
    if (PS_T[n] == "id" && ps_is(":")) return ps_labeled(PS_A[n], ctx)
    ps_semi()
    v = ps_node("expr", n)
    PS_L[v] = PS_L[n]
    return v
}

function ps_block(   n) {
    ps_expect("{")
    if (ps_is("}")) {
        lx_next()
        if (!PS_emptyblock) {
            PS_emptyblock = ps_node("block")
            PS_T[PS_emptyblock] = "block"; PS_N[PS_emptyblock] = 0; PS_DL[PS_emptyblock] = 0
        }
        return PS_emptyblock
    }
    n = ps_node("block")
    sc_push("block")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(n, ps_statement(0))
    PS_DL[n] = sc_pop()
    ps_expect("}")
    return n
}

function ps_vardecls(kind, forhead,   n, d) {
    n = ps_node("var", kind)
    while (!PS_err) {
        if ((kind == "using" || kind == "awaitusing") && PS_t != "id") {
            ps_error("using binding must be an identifier", PS_ln); return n
        }
        d = ps_node("decl", ps_bindtarget(), 0)
        if (ps_is("=")) {
            lx_next()
            PS_B[d] = ps_assign()
            if (PS_T[PS_A[d]] == "id") ps_setname(PS_B[d], PS_A[PS_A[d]])
        } else if (!forhead) {
            if (kind == "const" || kind == "using" || kind == "awaitusing") { ps_error("missing initializer in lexical declaration", PS_ln); return n }
            if (PS_T[PS_A[d]] != "id") { ps_error("missing initializer in destructuring declaration", PS_ln); return n }
        }
        ps_push(n, d)
        if (!ps_eat(",")) break
    }
    return n
}
function ps_vardecl_stmt(kind,   n, line) {
    line = PS_ln
    lx_next()
    n = ps_vardecls(kind, 0)
    PS_L[n] = line
    ps_declvarnode(n, 0)
    ps_semi()
    return n
}

function ps_if(   n) {
    n = ps_node("if", 0, 0, 0)
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_B[n] = ps_statement(2)
    if (ps_isid("else")) { lx_next(); PS_C[n] = ps_statement(2) }
    return n
}
function ps_while(   n) {
    n = ps_node("while", 0, 0)
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_inloop++
    PS_B[n] = ps_statement(1)
    PS_inloop--
    return n
}
function ps_dowhile(   n) {
    n = ps_node("do", 0, 0)
    lx_next()
    PS_inloop++
    PS_A[n] = ps_statement(1)
    PS_inloop--
    if (!ps_expectid("while")) return n
    ps_expect("(")
    PS_B[n] = ps_expr_in()
    ps_expect(")")
    ps_eat(";")
    return n
}
function ps_with(   n) {
    n = ps_node("with", 0, 0)
    if (PS_strict) { ps_error("'with' in strict mode", PS_ln); return n }
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    PS_B[n] = ps_statement(1)
    return n
}

function ps_for(   n) {
    n = ps_for_head()
    if (!n) return 0
    PS_inloop++
    if (PS_T[n] == "for") PS_D[n] = ps_statement(1)
    else PS_C[n] = ps_statement(1)
    PS_inloop--
    PS_DL[n] = FR_pushed[n] ? sc_pop() : 0
    PS_clo[n] = (PS_clocnt != FR_clo0[n])
    return n
}
function ps_for_head(   line, isawait, n, init, test, update, kind, vn, pushed, clo0, isof, isin, t, startasync, left, cv0, right, i, d0) {
    line = PS_ln
    lx_next()
    isawait = 0
    if (ps_isid("await")) {
        if (!PS_inasync) { ps_error("for await outside async function", line); return 0 }
        isawait = 1
        if (PS_fnkind_top) PS_hastla = 1
        lx_next()
    }
    if (!ps_expect("(")) return 0
    clo0 = PS_clocnt
    pushed = 0; init = 0; vn = 0; isof = 0; isin = 0
    if (ps_is(";")) {
        if (isawait) { ps_error("for await requires 'of'", line); return 0 }
    } else {
        kind = ""
        if (PS_t == "id" && !PS_esc) {
            if (PS_v == "using" || PS_v == "await") kind = ps_using_kind(1)
            if (PS_v == "var" || PS_v == "const") kind = PS_v
            else if (PS_v == "let") {
                ps_peek()
                if ((PK_t == "id" && !(PK_v == "in" && !PK_esc)) || (PK_t == "p" && (PK_v == "[" || PK_v == "{"))) kind = "let"
            }
        }
        if (kind != "") {
            if (kind != "var") { sc_push("for"); pushed = 1 }
            if (kind == "awaitusing") lx_next()
            lx_next()
            PS_noin = 1
            vn = ps_vardecls(kind, 1)
            PS_noin = 0
            PS_L[vn] = line
            isof = ps_isid("of"); isin = ps_isid("in")
            if (PS_err) return 0
            if (isof || isin) {
                if (isin && (kind == "using" || kind == "awaitusing")) { ps_error("using declaration in for-in", line); return 0 }
                if (PS_N[vn] != 1) { ps_error("invalid for-" (isof ? "of" : "in") " declaration", line); return 0 }
                d0 = PS_K[vn, 1]
                if (PS_B[d0]) {
                    if (isof || PS_strict || kind != "var" || PS_T[PS_A[d0]] != "id") { ps_error("for-" (isof ? "of" : "in") " loop variable declaration may not have an initializer", line); return 0 }
                }
                ps_declvarnode(vn, isof)
                left = vn
            } else {
                if (isawait) { ps_error("for await requires 'of'", line); return 0 }
                for (i = 1; i <= PS_N[vn]; i++) {
                    d0 = PS_K[vn, i]
                    if (!PS_B[d0] && (kind == "const" || kind == "using" || kind == "awaitusing" || PS_T[PS_A[d0]] != "id")) { ps_error("missing initializer in declaration", line); return 0 }
                }
                ps_declvarnode(vn, 0)
                init = vn
            }
        } else {
            startasync = (PS_t == "id" && PS_v == "async" && !PS_esc)
            t = (PS_t == "id" && PS_v == "let" && !PS_esc)
            PS_noin = 1
            cv0 = PS_cvd; PS_cvd = 1
            init = ps_expr()
            PS_cvd = cv0
            PS_noin = 0
            isof = ps_isid("of"); isin = ps_isid("in")
            if (isof || isin) {
                if (isof && t) { ps_error("for-of left-hand side may not start with 'let'", line); return 0 }
                if (isof && startasync && !isawait && PS_T[init] == "id" && PS_A[init] == "async") { ps_error("for (async of ...) is not allowed", line); return 0 }
                if (PS_T[init] == "arr" || PS_T[init] == "obj") {
                    if (!ps_topattern(init, 0)) { ps_error("invalid destructuring assignment target", line); return 0 }
                    PS_ci = ""
                } else if (!ps_simpletarget(init)) { ps_error("invalid for-" (isof ? "of" : "in") " left-hand side", line); return 0 }
                left = init
            } else {
                if (PS_ci != "") { ps_error(PS_ci, PS_cil); return 0 }
                if (isawait) { ps_error("for await requires 'of'", line); return 0 }
            }
        }
    }
    if (isof || isin) {
        if (isin && isawait) { ps_error("for await requires 'of'", line); return 0 }
        lx_next()
        if (isof) right = ps_assign_in()
        else right = ps_expr_in()
        ps_expect(")")
        n = ps_node(isof ? "forof" : "forin", left, right, 0, isawait)
    } else {
        ps_expect(";")
        test = 0; update = 0
        if (!ps_is(";")) test = ps_expr_in()
        ps_expect(";")
        if (!ps_is(")")) update = ps_expr_in()
        ps_expect(")")
        n = ps_node("for", init, test, update, 0)
    }
    PS_L[n] = line
    FR_pushed[n] = pushed; FR_clo0[n] = clo0
    return n
}

function ps_try(   n) {
    n = ps_node("try", 0, 0, 0, 0)
    PS_DL[n] = 0
    lx_next()
    PS_A[n] = ps_block()
    if (ps_isid("catch")) ps_try_catch(n)
    if (ps_isid("finally")) { lx_next(); PS_D[n] = ps_block() }
    if (!PS_C[n] && !PS_D[n] && !PS_err) ps_error("missing catch or finally after try", PS_L[n])
    return n
}
function ps_try_catch(n,   name, c) {
    lx_next()
    sc_push("catch")
    if (ps_eat("(")) {
        if (PS_t == "id") {
            name = PS_v
            if (!ps_chkid(name, PS_esc, "bind")) return
            PS_B[n] = ps_node("id", name)
            SC_cp[SC_cur, name] = 1; sc_touch(SC_cur, name)
            lx_next()
        } else {
            PS_B[n] = ps_bindtarget()
            ps_declpattern(PS_B[n], "catch")
        }
        ps_expect(")")
    }
    c = ps_node("block")
    PS_C[n] = c
    ps_expect("{")
    while (!ps_is("}") && PS_t != "eof" && !PS_err) ps_push(c, ps_statement(0))
    PS_DL[n] = sc_pop()
    ps_expect("}")
}

function ps_switch(   n, c) {
    n = ps_node("switch", 0)
    SW_def[n] = 0
    lx_next()
    ps_expect("(")
    PS_A[n] = ps_expr_in()
    ps_expect(")")
    ps_expect("{")
    sc_push("switch")
    PS_insw++
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        c = ps_node("case", 0)
        if (ps_isid("case")) { lx_next(); PS_A[c] = ps_expr_in() }
        else if (ps_isid("default")) {
            if (SW_def[n]) { ps_error("duplicate default clause", PS_ln); break }
            SW_def[n] = 1; lx_next()
        } else { ps_unexpected(); break }
        ps_expect(":")
        while (!ps_is("}") && !ps_isid("case") && !ps_isid("default") && PS_t != "eof" && !PS_err) ps_push(c, ps_statement(0))
        ps_push(n, c)
    }
    PS_insw--
    PS_DL[n] = sc_pop()
    ps_expect("}")
    return n
}

function ps_labeled(label, ctx,   idx, t, j) {
    for (j = PS_lblbase + 1; j <= PS_nlbl; j++) if (PS_lbl[j] == label) { ps_error("duplicate label '" label "'", PS_ln); return 0 }
    lx_next()
    idx = ++PS_nlbl
    PS_lbl[idx] = label
    t = "other"
    if (PS_t == "id" && !PS_esc && (PS_v == "for" || PS_v == "while" || PS_v == "do")) t = "loop"
    else if (PS_t == "id" && !(PS_v in PS_rsv)) {
        ps_peek()
        if (PK_t == "p" && PK_v == ":") t = "pending"
    }
    PS_lbltype[idx] = t
    if (t != "pending") for (j = idx - 1; j > PS_lblbase && PS_lbltype[j] == "pending"; j--) PS_lbltype[j] = t
    j = ps_statement((ctx == 0 || ctx == 3) ? 3 : 1)
    PS_nlbl = idx - 1
    t = ps_node("labeled", label, j)
    return t
}

# ------------------------------------------------------------------ classes (slim)
# Decorators use a restricted member/call grammar unless parenthesized.
function ps_decorator_list(   list, e, call) {
    list = ps_node("decorators")
    while (ps_eat("@") && !PS_err) {
        if (ps_is("(")) e = ps_paren()
        else {
            if (PS_t != "id") { ps_unexpected(); break }
            e = ps_idref()
            while (ps_eat(".")) e = ps_member_name(e, 0)
            if (ps_is("(")) { call = ps_node("call", e, 0, 0, 0); ps_args(call); e = call }
        }
        ps_push(list, e)
    }
    return list
}
function ps_decorators_attach(n, list,   i) {
    DC_n[n] = PS_N[list]
    for (i = 1; i <= PS_N[list]; i++) DC_expr[n, i] = PS_K[list, i]
}
function ps_decorated_class(isdecl, defname,   list, n, start, line) {
    start = PS_s; line = PS_ln
    list = ps_decorator_list()
    if (!ps_isid("class")) { ps_unexpected(); return 0 }
    n = ps_class(isdecl, defname)
    if (n) { ps_decorators_attach(n, list); PS_S[n] = start; PS_L[n] = line }
    return n
}
function ps_class(isdecl, defname,   n) {
    n = ps_class_head(isdecl, defname)
    if (!n) return 0
    ps_class_body(n)
    ps_class_end(n)
    return n
}
function ps_class_head(isdecl, defname,   n, line, spos, name, esc, strict0) {
    line = PS_ln; spos = PS_s
    lx_next()
    strict0 = PS_strict; PS_strict = 1
    name = ""
    if (PS_t == "id" && !ps_isid("extends")) {
        name = PS_v; esc = PS_esc
        if (!ps_chkid(name, esc, "bind")) { PS_strict = strict0; return 0 }
        lx_next()
    } else if (isdecl && !defname) { ps_unexpected(); PS_strict = strict0; return 0 }
    n = ps_node("class", name, 0, 0, 0)
    PS_L[n] = line; PS_S[n] = spos
    CL_decl[n] = isdecl; CL_bind[n] = (name == "" ? "*default*" : name); CL_inferred[n] = (defname && name == "") ? "default" : ""; CL_np[n] = 0
    CL_strict0[n] = strict0; CL_ctorseen[n] = 0; CL_derived[n] = 0
    PS_clocnt++
    if (isdecl) {
        PS_strict = strict0
        sc_decllex("class", CL_bind[n], n)
        PS_strict = 1
    }
    if (ps_isid("extends")) {
        lx_next(); PS_B[n] = ps_lhs(); CL_derived[n] = 1
        if (ps_isarrow(PS_B[n])) { ps_error("unexpected arrow function in class heritage", PS_ln); return n }
    }
    ps_expect("{")
    PC_d++; PC_nn[PC_d] = 0; PC_nu[PC_d] = 0
    return n
}
function ps_class_body(n,   m) {
    while (!ps_is("}") && PS_t != "eof" && !PS_err) {
        if (ps_eat(";")) continue
        m = ps_class_member(n)
        if (m) ps_push(n, m)
    }
}
function ps_class_end(n,   cctor, name) {
    ps_privend(n)
    PS_E[n] = PS_e
    ps_expect("}")
    PS_E[n] = PS_pe
    PS_strict = CL_strict0[n]
    name = PS_A[n]
    cctor = PS_C[n]
    if (!cctor) {
        cctor = ps_fnnode(CL_derived[n] ? "derived" : "class", 0, 0, name, PS_S[n])
        FN_default[cctor] = 1; FN_params[cctor] = ps_node("params"); FN_body[cctor] = ps_node("body")
        FN_strict[cctor] = 1; PS_L[cctor] = PS_L[n]
    }
    FN_name[cctor] = name
    PS_S[cctor] = PS_S[n]; PS_E[cctor] = PS_E[n]
    PS_C[n] = cctor
}
function ps_class_member(n,   m, dec, accflag) {
    dec = 0
    if (ps_is("@")) dec = ps_decorator_list()
    m = ps_node("cmem", "", 0, "method", 0)
    if (dec) ps_decorators_attach(m, dec)
    CM_static[m] = 0; CM_priv[m] = ""; CX_async[m] = 0; CX_gen[m] = 0; CX_ms[m] = PS_s
    if (ps_isid("static")) {
        ps_peek()
        if (PK_t == "p" && PK_v == "{") {
            if (dec) { ps_error("static blocks cannot be decorated", PS_ln); return 0 }
            lx_next(); return ps_static_block()
        }
        if (!(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}"))) { CM_static[m] = 1; lx_next(); CX_ms[m] = PS_s }
    }
    accflag = 0
    if (ps_isid("accessor")) {
        ps_peek()
        if (!PK_nl && PK_t != "eof" && !(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}"))) {
            accflag = 1; lx_next()
        }
    }
    if (!accflag) ps_class_mods(m)
    ps_propkey()
    if (PS_err) return 0
    PS_A[m] = PS_pk; PS_D[m] = PS_pkc; CX_kt[m] = PS_pkt; CX_name[m] = PS_pkname
    if (ps_is("(")) {
        if (accflag) { ps_unexpected(); return 0 }
        return ps_class_method(n, m)
    }
    m = ps_class_field(m)
    if (accflag && m) PS_C[m] = "accessor"
    return m
}
function ps_class_mods(m,   mod) {
    if (PS_t == "id" && !PS_esc && (PS_v == "async" || PS_v == "get" || PS_v == "set")) {
        mod = PS_v
        ps_peek()
        if (!(PK_t == "p" && (PK_v == "(" || PK_v == "=" || PK_v == ";" || PK_v == "}")) && !(mod == "async" && PK_nl) && !((mod == "get" || mod == "set") && PK_t == "p" && PK_v == "*") && PK_t != "eof") {
            lx_next()
            if (mod == "async") CX_async[m] = 1
            else PS_C[m] = mod
        }
    }
    if (ps_is("*")) { lx_next(); CX_gen[m] = 1 }
}
function ps_class_method(n, m,   f, ctorflag, kt) {
    kt = CX_kt[m]
    ctorflag = (!CM_static[m] && kt != "computed" && kt != "priv" && utf8(PS_A[m]) == "constructor")
    if (kt == "priv") ps_privdecl(CX_name[m], PS_C[m] == "method" ? "other" : PS_C[m], CM_static[m])
    if (CM_static[m] && kt != "computed" && kt != "priv" && utf8(PS_A[m]) == "prototype") { ps_error("classes may not have a static property named 'prototype'", PS_ln); return 0 }
    PS_mstart = CX_ms[m]
    if (ctorflag) {
        if (DC_n[m]) { ps_error("class constructor cannot be decorated", PS_ln); return 0 }
        if (PS_C[m] != "method" || CX_async[m] || CX_gen[m]) { ps_error("class constructor may not be an accessor, generator or async", PS_ln); return 0 }
        if (CL_ctorseen[n]) { ps_error("a class may only have one constructor", PS_ln); return 0 }
        CL_ctorseen[n] = 1
        PS_C[n] = ps_method(CL_derived[n] ? "derived" : "class", 0, 0, PS_A[m], 0)
        return 0
    }
    f = ps_method(PS_C[m], CX_async[m], CX_gen[m], PS_A[m], PS_D[m])
    PS_B[m] = f
    if (kt == "priv") { CM_priv[m] = CX_name[m]; PS_A[m] = ""; FN_name[f] = "#" CX_name[m] }
    return m
}
function ps_class_field(m,   f, kn, kt) {
    kt = CX_kt[m]
    kn = (kt == "computed" || kt == "priv") ? "" : utf8(PS_A[m])
    if (PS_C[m] != "method" || CX_async[m] || CX_gen[m]) { ps_unexpected(); return 0 }
    if (kt != "computed" && kt != "priv" && (kn == "constructor" || (CM_static[m] && kn == "prototype"))) { ps_error("invalid field name '" kn "'", PS_ln); return 0 }
    if (kt == "priv") ps_privdecl(CX_name[m], "other", CM_static[m])
    PS_C[m] = "field"
    if (ps_is("=")) {
        lx_next()
        f = ps_field_init(CX_ms[m])
        PS_B[m] = f
        if (kt != "computed") ps_setname(FN_body[f], kt == "priv" ? "#" CX_name[m] : kn)
    }
    ps_semi()
    if (kt == "priv") { CM_priv[m] = CX_name[m]; PS_A[m] = "" }
    return m
}

function ps_declvarnode(n, forof,   i, kind) {
    kind = PS_A[n]
    PS_forofvar = forof
    for (i = 1; i <= PS_N[n]; i++) ps_declpattern(PS_A[PS_K[n, i]], (kind == "using" || kind == "awaitusing") ? "const" : kind)
    PS_forofvar = 0
    if (kind == "using" || kind == "awaitusing") {
        DL_using[SC_dl[SC_cur]] = (kind == "awaitusing" ? 2 : (DL_using[SC_dl[SC_cur]] ? DL_using[SC_dl[SC_cur]] : 1))
        if (kind == "awaitusing" && PS_fnkind_top) PS_hastla = 1
    }
}

# Recognize contextual declarations without consuming the current token.
function ps_using_kind(forhead,   kind) {
    kind = ""
    lx_save(89)
    if (ps_isid("await") && PS_inasync) {
        lx_next()
        if (!PS_nl && ps_isid("using")) kind = "awaitusing"
    } else if (ps_isid("using")) kind = "using"
    if (kind != "") {
        lx_next()
        if (PS_nl || PS_t != "id" || ps_isid("in") || ps_isid("instanceof")) kind = ""
        else if (forhead && kind == "using" && ps_isid("of")) {
            # `using of iterable` assigns to using; `using of = expr`
            # instead declares a resource whose binding name is of.
            lx_next()
            if (!ps_is("=")) kind = ""
        }
    }
    lx_restore(89)
    return kind
}
function ps_using_stmt(kind,   n, line) {
    line = PS_ln
    if (kind == "awaitusing") lx_next()
    lx_next()
    n = ps_vardecls(kind, 0)
    PS_L[n] = line
    ps_declvarnode(n, 0)
    ps_semi()
    return n
}
# Module declarations. Record requested modules in source order independently
# of imports: even `import {} from ...` must load its target.
function mp_wellformed(h,   n,i,u,lo) {
    n=length(h)
    for (i=1;i<=n;i+=4) {
        u=v_unit(substr(h,i,4))
        if (u>=55296 && u<56320) {
            if (i+4>n) return 0
            lo=v_unit(substr(h,i+4,4))
            if (lo<56320 || lo>=57344) return 0
            i+=4
        } else if (u>=56320 && u<57344) return 0
    }
    return 1
}
function mp_name(    name) {
    if (PS_t=="str") {
        if (!mp_wellformed(PS_v)) ps_error("lone surrogate in module name",PS_ln)
        name=utf8(PS_v)
        if (PS_oct) ps_error("octal escape in module name",PS_ln)
    } else if (PS_t=="id") name=PS_v
    else { ps_unexpected(); return "" }
    lx_next(); return name
}
function mp_request(phase,   r,i,key,val,seen) {
    r=PS_root
    if (PS_t!="str") { ps_unexpected(); return }
    MpSpec=mp_name(); MpType=""
    if (ps_eatid("with")) {
        ps_expect("{")
        while (!PS_err && !ps_is("}")) {
            key=mp_name(); ps_expect(":")
            if (PS_t!="str") { ps_unexpected(); return }
            val=mp_name()
            if (key in seen) { ps_error("duplicate import attribute",PS_ln); return }
            seen[key]=1
            MpType=key=="type" && val!=""?val:"!invalid"
            if (!ps_eat(",")) break
        }
        ps_expect("}")
    }
    ps_semi()
    for (i=1;i<=MR_n[r];i++) if (MR_spec[r,i]==MpSpec && MR_type[r,i]==MpType && MR_phase[r,i]==phase) return
    i=++MR_n[r]; MR_spec[r,i]=MpSpec; MR_type[r,i]=MpType; MR_phase[r,i]=phase
}
function mp_import(imported,name,star,   r,i) {
    r=PS_root
    if (!ps_chkid(name,0,"bind")) return
    ps_declname(name,"import")
    i=++MI_n[r]; MI_imported[r,i]=imported; MI_local[r,i]=name; MI_star[r,i]=star
}
function mp_binding(    s) {
    if (PS_t!="id") { ps_unexpected(); return "" }
    s=PS_v; lx_next(); return s
}
function ps_import_decl(   r,start,i,phase,named,name,quoted,local) {
    r=PS_root; start=MI_n[r]+1; lx_next()
    if (PS_t!="str") {
        if (ps_isid("source")) {
            lx_save(90); lx_next()
            if (PS_t=="id" && PS_v!="from") { phase="source"; lx_restore(90); lx_next() }
            else if (PS_t=="id" && PS_v=="from") {
                lx_next()
                if (PS_t=="id" && PS_v=="from") { phase="source"; lx_restore(90); lx_next() }
                else lx_restore(90)
            } else lx_restore(90)
        }
        if (ps_isid("defer")) {
            ps_peek()
            if (PK_v=="*") { phase="defer"; lx_next() }
        }
        named=1
        if (PS_t=="id") {
            local=mp_binding(); mp_import("default",local,0)
            named=phase!="source" && ps_eat(",")
        }
        if (named) {
            if (ps_eat("*")) { ps_expectid("as"); mp_import("*",mp_binding(),1) }
            else {
                ps_expect("{")
                while (!PS_err && !ps_is("}")) {
                    quoted=PS_t=="str"; name=mp_name()
                    if (ps_eatid("as")) local=mp_binding()
                    else if (quoted) { ps_unexpected(); break }
                    else local=name
                    mp_import(name,local,0)
                    if (!ps_eat(",")) break
                }
                ps_expect("}")
            }
        }
        ps_expectid("from")
    }
    mp_request(phase)
    for (i=start;i<=MI_n[r];i++) {
        MI_spec[r,i]=MpSpec; MI_type[r,i]=MpType; MI_phase[r,i]=phase
    }
    return ps_node("empty")
}
function mp_export(name,local,spec,imported,type,star,ns,    r,i) {
    r=PS_root
    if (!star) {
        if (MpSeen[str(name)]==PS_sid) { ps_error("duplicate export '" name "'",PS_ln); return }
        MpSeen[str(name)]=PS_sid
    }
    i=++ME_n[r]; ME_name[r,i]=name; ME_local[r,i]=local; ME_spec[r,i]=spec
    ME_imported[r,i]=imported; ME_type[r,i]=type; ME_star[r,i]=star; ME_ns[r,i]=ns
}
function mp_bound(n,    i,t) {
    t=PS_T[n]
    if (t=="id") mp_export(PS_A[n],PS_A[n])
    else if (t=="pprop") mp_bound(PS_B[n])
    else if (t=="decl" || t=="default" || t=="rest") mp_bound(PS_A[n])
    else for (i=1;i<=PS_N[n];i++) mp_bound(PS_K[n,i])
}
function ps_export_decl(   n,i,j,def,pos,async,star,name,local,src,alias,quoted,external) {
    lx_next()
    if (ps_eat("*")) {
        star=!ps_eatid("as"); if (!star) { name=mp_name(); external=1 }
        ps_expectid("from"); mp_request(""); mp_export(name,"",MpSpec,"*",MpType,star,external+0)
        return ps_node("empty")
    }
    if (ps_eat("{")) {
        while (!ps_is("}") && !PS_err) {
            i++; quoted[i]=PS_t=="str"; src[i]=mp_name(); alias[i]=ps_eatid("as")?mp_name():src[i]
            if (!ps_eat(",")) break
        }
        ps_expect("}"); external=ps_eatid("from")
        if (external) mp_request(""); else ps_semi()
        for (j=1;j<=i && !PS_err;j++) {
            if (external) mp_export(alias[j],"",MpSpec,src[j],MpType,0,0)
            else {
                if (quoted[j] || !ps_chkid(src[j],0,"ref")) { ps_error("invalid local export",PS_ln); break }
                mp_export(alias[j],src[j])
            }
        }
        return ps_node("empty")
    }
    def=ps_eatid("default"); pos=PS_s
    if (ps_isid("async")) {
        ps_peek(); async=PK_t=="id" && PK_v=="function" && !PK_nl && !PK_esc
        if (async) lx_next()
    }
    if (ps_isid("function")) { n=ps_function_decl(async,pos,def); local=FN_bind[n] }
    else if (ps_isid("class")) { n=ps_class(1,def); local=CL_bind[n] }
    else if (def) {
        n=ps_assign(); ps_setname(n,"default"); ps_semi()
        local="*default*"; sc_decllex("let",local,0); n=ps_node("exportdefault",n)
    } else if (ps_isid("var") || ps_isid("const") || ps_isid("let")) {
        n=ps_statement(0); mp_bound(n); return n
    } else { ps_unexpected(); return 0 }
    mp_export(def?"default":local,local)
    return n
}
function module_early(r,   i,name) {
    for (i=1;i<=ME_n[r];i++) {
        name=ME_local[r,i]
        if (name!="" && !((SC_cur,name) in SC_lex) && !((SC_cur,name) in SC_var)) {
            ps_error("undeclared export '" name "'",PS_ln); return
        }
    }
}
# Postfix bytecode. Operands are ids, raw identifier names or absolute PCs.
# Function bodies are emitted out of line, so a closure never falls through
# into its own body. The AST may be discarded as soon as compilation finishes.
function cg_program(root,    first,i) {
    CpStrict=0
    first=CpUnits+1
    cp_unit(root)
    for (i=first;i<=CpUnits && !FAULT && !EX;i++) {
        CpU=i
        cp_body(CpNode[i])
        delete CpNode[i]
    }
    return first
}
function cp_unit(f,    u) {
    if (CpGeneration[f]==PS_sid && CpId[f]) return CpId[f]
    u=++CpUnits; CpNode[u]=f; CpGeneration[f]=PS_sid; CpId[f]=u
    FKind[u]=FN_kind[f]; Strict[u]=FN_strict[f]; Fname[u]=FN_name[f]
    Arrow[u]=(FKind[u]=="arrow"); Async[u]=FN_async[f]; Generator[u]=FN_gen[f]
    Length[u]=FN_len[f]+0; Simple[u]=FN_simple[f]; ParamExprs[u]=FN_pexprs[f]
    SelfBind[u]=FN_selfbind[f]; UsesArgs[u]=FN_usesargs[f]; UsesEval[u]=FN_useseval[f]
    UsesThis[u]=FN_usesthis[f]; DefaultCtor[u]=FN_default[f]
    SrcId[u]=PS_sid; SrcPos[u]=PS_S[f]; SrcLen[u]=PS_E[f]-PS_S[f]
    return u
}
function cp_decl(name,kind,f,    i) {
    i=++Decls[CpU]; Dname[CpU,i]=name; Dkind[CpU,i]=kind
    if (kind=="function") Dunit[CpU,i]=cp_unit(f)
}
function cp_module(f,u,   i) {
    HasTLA[u]=FN_tla[f]
    Imports[u]=MI_n[f]; Exports[u]=ME_n[f]; Reqs[u]=MR_n[f]
    for (i=1;i<=Imports[u];i++) {
        Spec[u,i]=MI_spec[f,i]; ImportType[u,i]=MI_type[f,i]; ImportPhase[u,i]=MI_phase[f,i]
        Imported[u,i]=MI_imported[f,i]; Local[u,i]=MI_local[f,i]; ImportStar[u,i]=MI_star[f,i]
    }
    for (i=1;i<=Exports[u];i++) {
        Exported[u,i]=ME_name[f,i]; ELocal[u,i]=ME_local[f,i]; ESpec[u,i]=ME_spec[f,i]
        EImported[u,i]=ME_imported[f,i]; EType[u,i]=ME_type[f,i]; EStar[u,i]=ME_star[f,i]; ENs[u,i]=ME_ns[f,i]
    }
    for (i=1;i<=Reqs[u];i++) {
        ReqSpec[u,i]=MR_spec[f,i]; ReqType[u,i]=MR_type[f,i]; ReqPhase[u,i]=MR_phase[f,i]
    }
}
function cp_body(f,    u,i,k,j,d,p,n) {
    u=CpU; CpCn=0; CpLine=PS_L[f]; Start[u]=CpEnd+1; d=PS_DL[f]; p=FN_params[f]
    if (FKind[u]=="module") cp_module(f,u)
    for (i=1;i<=FV_n[f];i++) cp_decl(FV_name[f,i],FV_ab[f,i]?"fvar":"var")
    for (i=1;i<=FF_n[f];i++) {
        j=FF_node[f,i]; cp_decl(FN_bind[j]!=""?FN_bind[j]:FN_name[j],"function",j)
    }
    for (i=1;i<=DL_c[d];i++) {
        k=DL_kind[d,i]; cp_decl(DL_name[d,i],k=="class"?"let":k,DL_node[d,i])
    }
    if (Simple[u]) {
        Params[u]=PS_N[p]+0
        for (i=1;i<=Params[u];i++) Param[u,i]=PS_A[PS_K[p,i]]
    } else {
        PNames[u]=FP_n[f]
        for (i=1;i<=PNames[u];i++) PName[u,i]=FP_name[f,i]
        for (i=1;i<=PS_N[p];i++) {
            n=PS_K[p,i]
            if (PS_T[n]=="rest") { emit("REST",i-1); n=PS_A[n] }
            else emit("ARG",i-1)
            cp_pattern(n,1)
        }
    }
    if (ParamExprs[u]) emit("BODYSCOPE")
    if (Generator[u]) emit("GENSTART")
    if (DefaultCtor[u] && FKind[u]=="derived") {
        emit("SUPERCTOR"); emit("ARGS"); emit("SUPERCALLA"); emit("SUPERBIND"); emit("RET")
    } else if (FN_expr[f]) {
        cp_expr(FN_body[f],0,1); emit("RET")
    } else cp_statements(FN_body[f])
    emit("END")
}
function cp_scopedecls(d,    i,k) {
    for (i=1;i<=DL_c[d];i++) {
        k=DL_kind[d,i]; emit(k=="const"?"CONST":"LET",DL_name[d,i])
    }
    for (i=1;i<=DL_c[d];i++) if (DL_kind[d,i]=="function") {
        emit("FUNC",cp_unit(DL_node[d,i])); emit("INIT",DL_name[d,i])
    }
}
function cp_directtarget(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    return PS_T[e]=="id" || PS_T[e]=="member" || PS_T[e]=="call" || PS_T[e]=="chain"
}
function cp_destdirect(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    return PS_T[e]=="id" || PS_T[e]=="member"
}
function cp_pattern(n,init,   t,a,b,i,p,j,x,key,rest,q) {
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]
    if (t=="default") {
        emit("DUP"); x=emit("JNUND"); emit("POP")
        if (PS_T[a]=="id") cp_named(b,PS_A[a]); else cp_expr(b)
        patch(x); cp_pattern(a,init)
    } else if (t=="arrpat") {
        emit("GETITER",0); x=emit("TRY",0,0)
        for (i=1;i<=PS_N[n];i++) {
            p=PS_K[n,i]
            if (PS_T[p]=="rest") {
                q=PS_A[p]
                if (!init && cp_directtarget(q)) {
                    cp_expr(q,1); emit("ITERREST",1); emit("SET"); emit("POP")
                } else { emit("ITERREST",0); cp_pattern(q,init) }
            } else if (!init && PS_T[p]=="default" && cp_directtarget(PS_A[p])) {
                q=PS_A[p]
                cp_expr(q,1)
                emit("ITERSTEP",1)
                emit("DUP"); j=emit("JNUND"); emit("POP")
                if (PS_T[q]=="id") cp_named(PS_B[p],PS_A[q]); else cp_expr(PS_B[p])
                patch(j)
                emit("SET"); emit("POP")
            } else if (!init && PS_T[p]!="hole" && cp_directtarget(p)) {
                cp_expr(p,1)
                emit("ITERSTEP",1)
                emit("SET"); emit("POP")
            } else {
                emit("ITERSTEP",0)
                if (PS_T[p]=="hole") emit("POP"); else cp_pattern(p,init)
            }
        }
        emit("ENDTRY"); emit("NORMAL"); B[x]=CpEnd+1; emit("ITERFIN"); emit("FINALLY")
    } else if (t=="objpat") {
        emit("RTCHK"); rest=PS_T[PS_K[n,PS_N[n]]]=="rest"
        if (rest) emit("ARRAY")
        for (i=1;i<=PS_N[n];i++) {
            p=PS_K[n,i]
            if (PS_T[p]=="rest") { emit("OBJREST"); cp_pattern(PS_A[p],init); break }
            emit("PICK",rest?1:0)
            if (PS_D[p]) { cp_expr(PS_D[p]); emit("TOKEY") }
            else emit("PUSH",str16(PS_A[p]))
            if (rest) emit("EXCLUDE")
            emit("PROP")
            if (!init && cp_destdirect(PS_B[p])) {
                cp_expr(PS_B[p],1)
                emit("SWAP"); emit("GET"); emit("SET"); emit("POP")
            } else if (!init && PS_T[PS_B[p]]=="default" && cp_destdirect(PS_A[PS_B[p]])) {
                cp_expr(PS_A[PS_B[p]],1)
                emit("SWAP"); emit("GET")
                emit("DUP"); x=emit("JNUND"); emit("POP")
                if (PS_T[PS_A[PS_B[p]]]=="id") cp_named(PS_B[PS_B[p]],PS_A[PS_A[PS_B[p]]])
                else cp_expr(PS_B[PS_B[p]])
                patch(x)
                emit("SET"); emit("POP")
            } else { emit("GET"); cp_pattern(PS_B[p],init) }
        }
        if (!rest) emit("POP")
    } else if (t=="id" && init) emit("INIT",a)
    else { cp_expr(n,1); emit("SWAP"); emit("SET"); emit("POP") }
}
function cp_class(n,    name,u,i,m,p,k,s,j,cs) {
    name=PS_A[n]; u=cp_unit(PS_C[n])
    Fname[u]=name!=""?name:CL_inferred[n]; SrcPos[u]=PS_S[n]; SrcLen[u]=PS_E[n]-PS_S[n]
    emit("SCOPE")
    if (name!="") emit("CONST",name)
    if (PS_B[n]) { cs=CpStrict; CpStrict=1; cp_expr(PS_B[n]); CpStrict=cs }
    emit("CLASS",u,PS_B[n]!=0)
    for (i=1;i<=CL_np[n];i++) emit("PRIVDECL",CL_pn[n,i])
    for (i=1;i<=PS_N[n];i++) {
        m=PS_K[n,i]; p=CM_priv[m]; k=PS_C[m]; s=CM_static[m]
        if (p!="" && k!="field" && k!="accessor") {
            cp_expr(PS_B[m]); emit("PRIVMETH",p,(s?"s":"") substr(k,1,1)); continue
        }
        if (p!="") emit("PRIVKEY",p)
        else if (k=="block") emit("PUSH",U)
        else if (PS_D[m]) { cs=CpStrict; CpStrict=1; cp_expr(PS_D[m]); CpStrict=cs; emit("TOKEY") }
        else emit("PUSH",str16(PS_A[m]))
        if (PS_B[m]) cp_expr(PS_B[m]); else emit("PUSH",U)
        if (k=="accessor" && p=="") emit("AUTODEF",0,s)
        else if (k=="field" || k=="block" || k=="accessor") emit("FIELDDEF",k,s)
        else emit("METHOD",substr(k,1,1),s)
    }
    if (name!="") { emit("PICK",1); emit("INIT",name) }
    emit("STATICINIT"); emit("UNSCOPE")
}
function emit(op,a,b,c,d,e,   pc) {
    pc=++CpEnd; Op[pc]=op; A[pc]=a; B[pc]=b
    X1[pc]=c; X2[pc]=d; X3[pc]=e
    Line[pc]=CpLine; StrictPC[pc]=CpStrict
    return pc
}
function patch(pc) { A[pc]=CpEnd+1 }
function cp_constval(n,   t) {
    t=PS_T[n]
    if (t=="num") return ps_numval(PS_A[n],PS_B[n])
    if (t=="str") return str16(PS_A[n])
    if (t=="true") return TRUE
    if (t=="false") return FALSE
    if (t=="null") return NIL
    return 0
}
function cp_jcond(n,jt,   e,t,op,l,r,c) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]=="bin") {
        op=PS_A[e]; l=PS_B[e]; r=PS_C[e]
        if (op=="==" || op=="!=" || op=="===" || op=="!==" || op=="<" || op=="<=" || op==">" || op==">=") {
            if (PS_T[l]=="id" && PS_T[r]=="id")
                return emit("CMPVVJ",0,op,PS_A[l],PS_A[r],jt)
            if (PS_T[l]=="id" && (c=cp_constval(r)))
                return emit("CMPVCJ",0,op,PS_A[l],c,jt)
            if ((c=cp_constval(l)) && PS_T[r]=="id")
                return emit("CMPCVJ",0,op,c,PS_A[r],jt)
        }
    }
    cp_expr(n)
    return jt ? emit("JT") : emit("JF")
}
function cp_discard(n,   e) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]=="update" && PS_T[PS_C[e]]=="id") {
        emit("UPDATEVAR",PS_A[PS_C[e]],(PS_A[e]=="++"?1:0)+(!PS_B[e]?2:0)+4)
        return 1
    }
    return 0
}
function cp_assign_stmt(n,   e,tgt,val,base,idx,iraw,upc,c) {
    e=n
    while (PS_T[e]=="paren") e=PS_A[e]
    if (PS_T[e]!="assign" || PS_A[e]!="=") return 0
    tgt=PS_B[e]; val=PS_C[e]
    if (PS_T[tgt]!="member" || PS_C[tgt]!="computed" || PS_D[tgt]) return 0
    base=PS_A[tgt]
    if (PS_T[base]!="id") return 0
    idx=PS_B[tgt]
    if (PS_T[idx]=="id") { iraw=PS_A[idx]; upc=0 }
    else if (PS_T[idx]=="update" && PS_T[PS_C[idx]]=="id") {
        iraw=PS_A[PS_C[idx]]
        upc=(PS_A[idx]=="++"?1:0)+(!PS_B[idx]?2:0)
    } else return 0
    if (PS_T[val]=="id") {
        emit("SETIVAR",PS_A[base],PS_A[val],iraw,upc,0)
        return 1
    }
    c=cp_constval(val)
    if (c) {
        emit("SETIVAR",PS_A[base],0,iraw,upc,c)
        return 1
    }
    return 0
}
function cp_named(n,name) {
    ps_setname(n,name)
    cp_expr(n)
}
function cp_target(n) {
    cp_expr(n,1)
    while (PS_T[n]=="paren") n=PS_A[n]
    if (PS_T[n]=="call") emit("BADTARGET")
}
function cp_optional() { CpOpt[++CpOptN]=emit("OPT") }
function cp_chain(n,ref,tail,   start,j) {
    start=CpOptN
    cp_expr(n,ref,tail)
    j=emit("JMP")
    while (CpOptN>start) patch(CpOpt[CpOptN--])
    emit("PUSH",U); patch(j)
}
function cp_expr(n,ref,tail,   t,a,b,c,d,i,j,k,q,v,x,y,z) {
    if (FAULT) return
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]; c=PS_C[n]; d=PS_D[n]; CpLine=PS_L[n]
    if (t=="id") { if (ref) emit("NAME",a); else emit("GETVAR",a) }
    else if (t=="str") emit("PUSH",str16(a))
    else if (t=="num") emit("PUSH",ps_numval(a,b))
    else if (t=="big") emit("PUSH",big_parse(a))
    else if (t=="true") emit("PUSH",TRUE)
    else if (t=="false") emit("PUSH",FALSE)
    else if (t=="null") emit("PUSH",NIL)
    else if (t=="this") emit("THIS")
    else if (t=="newtarget") emit("NEWTARGET")
    else if (t=="re") emit("REGEXP",a,b)
    else if (t=="fn") emit("FUNC",cp_unit(n))
    else if (t=="paren") cp_expr(a,ref,tail)
    else if (t=="class") cp_class(n)
    else if (t=="chain") cp_chain(a,ref,tail)
    else if (t=="seq") {
        for (i=1;i<=PS_N[n];i++) {
            cp_expr(PS_K[n,i],0,tail && i==PS_N[n]); if (i<PS_N[n]) emit("POP")
        }
    } else if (t=="cond") {
        x=cp_jcond(a,0); cp_expr(b,0,tail); y=emit("JMP"); patch(x); cp_expr(c,0,tail); patch(y)
    } else if (t=="logic") {
        cp_expr(b); emit("DUP"); x=emit(a=="&&"?"JF":(a=="||"?"JT":"JNNULL"))
        emit("POP"); cp_expr(c,0,tail); patch(x)
    } else if (t=="bin") {
        # Long left-associated chains need no recursive compiler frames.
        j=CpBinN
        while (PS_T[n]=="bin") { CpBin[++CpBinN]=n; n=PS_B[n] }
        cp_expr(n)
        while (CpBinN>j) {
            n=CpBin[CpBinN--]; cp_expr(PS_C[n])
            CpLine=PS_L[n]; emit("BINARY",PS_A[n])
        }
    } else if (t=="unary") {
        cp_expr(b,a=="typeof" || a=="delete")
        if (a=="typeof" || a=="delete") emit(toupper(a))
        else emit("UNARY",a)
    } else if (t=="update") {
        if (PS_T[c]=="id") emit("UPDATEVAR",PS_A[c],(a=="++"?1:0)+(!b?2:0))
        else { cp_target(c); emit("UPDATE",a=="++"?1:-1,!b) }
    } else if (t=="member") {
        if (PS_T[a]=="super") emit("THIS")
        else cp_expr(a)
        if (d) cp_optional()
        if (c=="dot") emit("PUSH",str16(b))
        else if (c=="priv") emit("PRIVKEY",b)
        else cp_expr(b)
        emit(PS_T[a]=="super"?"SUPERPROP":"PROP")
        if (!ref) emit("GET")
    } else if (t=="privin") { cp_expr(b); emit("PRIVIN",a) }
    else if (t=="assign") {
        if (PS_T[b]~/^(arrpat|objpat)$/) {
            cp_expr(c); emit("DUP"); cp_pattern(b,0); return
        }
        cp_target(b)
        if (a!="=") { emit("DUP"); emit("GET") }
        if (a=="&&=" || a=="||=" || a=="??=") {
            emit("DUP"); x=emit(a=="&&="?"JF":(a=="||="?"JT":"JNNULL")); emit("POP")
        }
        if (PS_T[b]=="id" && (a=="=" || x)) cp_named(c,PS_A[b]); else cp_expr(c)
        if (a!="=" && !x) emit("BINARY",substr(a,1,length(a)-1))
        emit("SET")
        if (x) { y=emit("JMP"); patch(x); emit("SWAP"); emit("DROP"); patch(y) }
    } else if (t=="arr") cp_array(n)
    else if (t=="obj") {
        emit("OBJECT")
        for (i=1;i<=PS_N[n];i++) {
            j=PS_K[n,i]; k=PS_A[j]; v=PS_B[j]; q=PS_C[j]
            if (q=="spread" || q=="proto") { cp_expr(v); emit(q=="spread"?"SPREADOBJ":"PROTO"); continue }
            if (PS_D[j]) { cp_expr(PS_D[j]); emit("TOKEY") }
            else emit("PUSH",str16(k))
            if (q=="method" || q=="get" || q=="set") { cp_expr(v); emit("OMETH",substr(q,1,1)) }
            else {
                if (PS_D[j]) cp_expr(v); else cp_named(v,utf8(k))
                emit("FIELD",0,PS_D[j] && ps_isanonfn(v))
            }
        }
    } else if (t=="call" || t=="new" || t=="supercall") {
        if (t=="supercall") emit("SUPERCTOR")
        else {
            cp_expr(a,1); if (d) cp_optional()
            emit("PRECALL")
        }
        for (i=1;i<=PS_N[n];i++) if (PS_T[PS_K[n,i]]=="spread") break
        z=(i<=PS_N[n]); if (z) cp_array(n)
        else for (i=1;i<=PS_N[n];i++) cp_expr(PS_K[n,i])
        while (PS_T[a]=="paren") a=PS_A[a]
        if (t=="supercall") {
            CpLine=PS_L[n]; emit(z?"SUPERCALLA":"SUPERCALL",PS_N[n],0); emit("SUPERBIND")
        } else {
            q=(!d && t=="call" && PS_T[a]=="id" && PS_A[a]=="eval") + (tail?2:0)
            CpLine=PS_L[n]; emit(toupper(t) (z?"A":""),PS_N[n],q)
        }
    } else if (t=="tpl") {
        emit("PUSH",str16(PS_Q[n,0]))
        for (i=1;i<=PS_N[n];i++) {
            cp_expr(PS_K[n,i]); emit("TOSTR"); emit("BINARY","+")
            emit("PUSH",str16(PS_Q[n,i])); emit("BINARY","+")
        }
    } else if (t=="ttpl") {
        cp_expr(a,1); emit("PRECALL"); j=++CpTpl; Tpl[j]=PS_N[b]+1
        for (i=0;i<Tpl[j];i++) {
            TplRaw[j,i+1]=str16(PS_QR[b,i]); TplCooked[j,i+1]=PS_QV[b,i]?str16(PS_Q[b,i]):U
        }
        emit("TEMPLATE",j)
        for (i=1;i<=PS_N[b];i++) cp_expr(PS_K[b,i])
        emit("CALL",Tpl[j],tail?2:0)
    } else if (t=="await") { cp_expr(a); emit("AWAIT") }
    else if (t=="yield") {
        if (a) cp_expr(a); else emit("PUSH",U)
        if (b) {
            emit("GETITER",Async[CpU]); emit("PUSH",U)
            x=emit("YIELDSTAR")
            if (Async[CpU]) emit("AWAIT")
            emit("YIELDRES",x)
            emit("DELEGATE",x); patch(x)
        }
        else { if (Async[CpU]) emit("AWAIT"); emit("YIELD") }
    } else if (t=="importmeta") emit("IMPORTMETA")
    else if (t=="import") { cp_expr(a); if (b) cp_expr(b); emit("IMPORT",c,b!=0) }
    else unsupported("expression " t)
}
function cp_array(n,   i,v) {
    emit("ARRAY")
    for (i=1;i<=PS_N[n];i++) {
        v=PS_K[n,i]
        if (PS_T[v]=="hole") emit("HOLE")
        else if (PS_T[v]=="spread") { cp_expr(PS_A[v]); emit("SPREAD") }
        else { cp_expr(v); emit("APPEND") }
    }
}
function frame_strict() { return StrictNow[FP] ? 1 : 0 }
# Raw property references defer ToPropertyKey until GetValue/PutValue, after
# ToObject checks the base value.
function raw_prepare(r,   k) {
    if (RawReady[r]) return RawKeyId[r]
    if (RawBase[r]==U || RawBase[r]==NIL) {
        fail("TypeError","Cannot read properties of " (RawBase[r]==U?"undefined":"null"))
        return U
    }
    k=tokey(RawKeyVal[r])
    if (EX || FAULT) return U
    RawKeyId[r]=k; RawReady[r]=1
    return k
}
# Environments use interned name IDs. A binding with value 0 is uninitialized.
function env_alloc(parent,   e) {
    e=++EnvCount; Outer[e]=parent
    GcZE[e]=GcZDepth; GcZEG[e]=GcZGen[GcZDepth]
    return e
}
function new_env(parent) { return env_alloc(parent) }
function bind(e,k,kind,v) {
    BindEpoch++
    if (!((e,k) in Binding)) EnvKey[e,++EnvN[e]]=k
    Binding[e,k]=kind; Cell[e,k]=v
    if (EnvGlobal[e] && (kind=="var" || kind=="function")) {
        if (!own(EnvGlobal[e],k)) define(EnvGlobal[e],k,v,"we")
        else if (kind=="function") put(EnvGlobal[e],k,v,0)
        Binding[e,k]="global"; Cell[e,k]=0
    }
}
function renew(e,   n,i,k) {
    n=new_env(Outer[e])
    for (i=1;i<=EnvN[e];i++) {
        k=EnvKey[e,i]; bind(n,k,Binding[e,k],Cell[e,k])
        if (Deletable[e,k]) Deletable[n,k]=1
    }
    return n
}
function delete_binding(e,k,   i,n) {
    delete Binding[e,k]; delete Cell[e,k]; delete Deletable[e,k]
    n=EnvN[e]
    for (i=1;i<=n;i++) if (EnvKey[e,i]==k) {
        EnvKey[e,i]=EnvKey[e,n]; delete EnvKey[e,n]; EnvN[e]=n-1; break
    }
    BindEpoch++
}
function resolve(e,k,   o,blocked) {
    while (e) {
        o=WithObj[e]
        if (o && has(o,k)) {
            blocked=get(o,W["unscopables"])
            if (!isobj(blocked) || !truth(get(blocked,k))) return e
        }
        if ((e,k) in Binding || (EnvGlobal[e] && has(EnvGlobal[e],k))) return e
        e=Outer[e]
    }
    return 0
}
function load_cell(e,k,   t) {
    if (!e) return fail("ReferenceError",text(k) " is not defined")
    if (WithObj[e]) {
        if (!has(WithObj[e],k)) {
            if (frame_strict()) return fail("ReferenceError",text(k) " is not defined")
            return U
        }
        return get(WithObj[e],k)
    }
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (t=="global" || t=="") {
        if (!EnvGlobal[e]) return fail("ReferenceError",text(k) " is not defined")
        return get(EnvGlobal[e],k)
    }
    if (t=="import") return load_cell(AliasEnv[e,k],AliasName[e,k])
    if (!Cell[e,k]) return fail("ReferenceError","uninitialized " text(k))
    return Cell[e,k]
}
function vm_lex(e,k,   h,t,v) {
    h=e
    while (h) {
        if (WithObj[h] || EnvGlobal[h]) return 0
        t=((h,k) in Binding) ? Binding[h,k] : ""
        if (t != "") {
            v=Cell[h,k]
            return v ? h : 0
        }
        h=Outer[h]
    }
    return 0
}
function vm_lex_pc(pc,slot,e,k,   h,t,v) {
    if (CBase[pc,slot]==e && CEpoch[pc,slot]==BindEpoch) return CLoc[pc,slot]
    h=e
    while (h) {
        if (WithObj[h] || EnvGlobal[h]) return 0
        t=((h,k) in Binding) ? Binding[h,k] : ""
        if (t != "") {
            v=Cell[h,k]
            if (v) { CBase[pc,slot]=e; CEpoch[pc,slot]=BindEpoch; CLoc[pc,slot]=h; return h }
            return 0
        }
        h=Outer[h]
    }
    return 0
}
function vm_lexval(e,raw,   k,t) {
    if (raw in v_su) k=v_su[raw]; else k=str(raw)
    while (e) {
        if (WithObj[e] || EnvGlobal[e]) return 0
        t=((e,k) in Binding) ? Binding[e,k] : ""
        if (t != "") return Cell[e,k]
        e=Outer[e]
    }
    return 0
}
function vm_nameval(a,   k,e,oe,t,v,h) {
    if (a in v_su) k=v_su[a]; else k=str(a)
    e=Env[FP]
    if (!WithObj[e]) {
        v=Cell[e,k]
        if (v!="") { if (v) return v }
        else if (!EnvGlobal[e]) {
            h=Outer[e]
            if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") { if (v) return v } }
        }
    }
    oe=WithObj[e]
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (oe || !t) {
        oe=Outer[e]
        if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
        else e=resolve(e,k)
        oe=WithObj[e]
        t=((e,k) in Binding) ? Binding[e,k] : ""
    }
    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
        v=Cell[e,k]
        if (!v) { fail("ReferenceError","uninitialized " text(k)); return U }
        return v
    }
    return load_cell(e,k)
}
function vm_updateval(a,b,   k,e,oe,t,v,w,h,loc) {
    if (a in v_su) k=v_su[a]; else k=str(a)
    e=Env[FP]; v=""; loc=0
    if (!WithObj[e]) {
        v=Cell[e,k]
        if (v!="") { if (v) loc=e }
        else if (!EnvGlobal[e]) {
            h=Outer[e]
            if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") { if (v) loc=h } }
        }
    }
    if (loc && v && T[v]=="number") {
        t=Binding[loc,k]
        if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
            w=num(N[v]+((b%2)?1:-1))
            if (!EX) Cell[loc,k]=w
            return (b>=2)?v:w
        }
    }
    oe=WithObj[e]
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (oe || !t) {
        oe=Outer[e]
        if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
        else e=resolve(e,k)
        oe=WithObj[e]
        t=((e,k) in Binding) ? Binding[e,k] : ""
    }
    if (!oe && (t=="param" || t=="let" || t=="var" || t=="function")) {
        v=Cell[e,k]
        if (v) {
            if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
            else {
                if (T[v]!="bigint") v=tonum(v)
                w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
            }
            if (EX) return U
            Cell[e,k]=w
            return (b>=2)?v:w
        }
        v=load_cell(e,k)
        if (EX) return U
        if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
        else {
            if (T[v]!="bigint") v=tonum(v)
            w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
        }
        if (EX) return U
        store_cell(e,k,w,0,frame_strict())
        if (EX) return U
        return (b>=2)?v:w
    }
    v=load_cell(e,k)
    if (EX) return U
    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
    else {
        if (T[v]!="bigint") v=tonum(v)
        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
    }
    if (EX) return U
    store_cell(e,k,w,0,frame_strict())
    if (EX) return U
    return (b>=2)?v:w
}
function store_cell(e,k,v,init,strict,   t,o) {
    if (!e && strict) return fail("ReferenceError",text(k) " is not defined")
    if (!e) return put(Global[R],k,v,0)
    if (WithObj[e]) {
        o=WithObj[e]
        if (!has(o,k) && strict) return fail("ReferenceError",text(k) " is not defined")
        return put(o,k,v,strict)
    }
    t=((e,k) in Binding) ? Binding[e,k] : ""
    if (t=="global" || t=="") {
        if (!EnvGlobal[e]) {
            if (strict) return fail("ReferenceError",text(k) " is not defined")
            bind(e,k,"var",v)
            return v
        }
        o=EnvGlobal[e]
        if (!has(o,k) && strict) return fail("ReferenceError",text(k) " is not defined")
        return put(o,k,v,strict)
    }
    if (!init) {
        if (t=="import") return fail("TypeError","assignment to import")
        if (!Cell[e,k]) return fail("ReferenceError","uninitialized " text(k))
        if (t=="self" && !strict) return v
        if (t=="const" || t=="self") return fail("TypeError","assignment to constant")
    }
    return Cell[e,k]=v
}
function var_scope(e) {
    while (e && !VarScope[e]) e=Outer[e]
    return e
}
# Validate every global declaration before creating even the first binding.
function eval_global_declarations(u,g,   i,k,t,existing) {
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        if (t!="var" && t!="function") continue
        existing=((g,k) in Binding ? Binding[g,k] : "")
        if (existing=="let" || existing=="const" || existing=="import")
            return fail("SyntaxError","redeclaration of " text(k))
        if (ob_getown(EnvGlobal[g],k)) {
            if (t=="function" && !index(ObF,"c") && (!index(ObF,"w") || !index(ObF,"e")))
                return fail("TypeError","cannot declare global function " text(k))
        } else if (!ob_isext(EnvGlobal[g])) return fail("TypeError","global object is not extensible")
    }
}
function global_declarations(u,e,   i,k,t,lexical,g,existing) {
    g=EnvGlobal[e]
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        lexical=(t=="let" || t=="const")
        existing=((e,k) in Binding ? Binding[e,k] : "")
        if (t=="fvar") continue
        if (existing=="let" || existing=="const")
            return fail("SyntaxError","redeclaration of " text(k))
        if (ob_getown(g,k)) {
            if (lexical && !index(ObF,"c")) return fail("SyntaxError","restricted global " text(k))
            if (t=="function" && !index(ObF,"c") && (!index(ObF,"w") || !index(ObF,"e")))
                return fail("TypeError","cannot declare global function " text(k))
        } else if (!lexical && !ob_isext(g)) return fail("TypeError","global object is not extensible")
    }
}
function instantiate(u,e,   i,k,t,v,dest,varenv,isEval,scope,blocked,before) {
    isEval=(FKind[u]=="eval")
    varenv=(isEval && !Strict[u]) ? var_scope(Outer[e]) : e
    VarScope[varenv]=1
    if (EnvGlobal[e]) {
        global_declarations(u,e)
        if (EX) return
    } else if (isEval && EnvGlobal[varenv]) {
        eval_global_declarations(u,varenv)
        if (EX) return
    }
    for (i=1;i<=Decls[u];i++) {
        k=str(Dname[u,i]); t=Dkind[u,i]
        dest=e
        if (t=="var" || t=="function" || t=="fvar") {
            dest=varenv
            if (isEval && dest!=e) {
                blocked=0
                for (scope=Outer[e];scope;scope=Outer[scope]) {
                    if (!WithObj[scope] && (scope,k) in Binding) {
                        if (Binding[scope,k]~/^(let|const|import)$/) { blocked=1; break }
                        if (scope!=dest && Binding[scope,k]!="catch") { blocked=1; break }
                    }
                    if (scope==dest) break
                }
                if (blocked) {
                    if (t=="fvar") continue
                    return fail("SyntaxError","redeclaration of " text(k))
                }
            }
        }
        if (t=="fvar") {
            if ((dest,k) in Binding && Binding[dest,k]~/^(let|const)$/) continue
            t="var"
        }
        before=((dest,k) in Binding)
        if (t=="var" && before) continue
        if (t=="function") v=closure(Dunit[u,i],e)
        else if (t=="var" && ParamExprs[u] && (Outer[e],k) in Binding && (Binding[Outer[e],k]=="param" || Binding[Outer[e],k]=="var")) v=Cell[Outer[e],k]
        else v=t=="var" ? U : 0
        if (EnvGlobal[dest] && t=="function") {
            if (ob_getown(EnvGlobal[dest],k)) {
                if (index(ObF,"c")) define(EnvGlobal[dest],k,v, isEval ? "wec" : "we")
            } else define(EnvGlobal[dest],k,v, isEval ? "wec" : "we")
        } else if (isEval && EnvGlobal[dest] && !own(EnvGlobal[dest],k)) define(EnvGlobal[dest],k,v,"wec")
        bind(dest,k,t,v)
        if (isEval && !EnvGlobal[dest] && !before && (t=="var" || t=="function")) Deletable[dest,k]=1
    }
}
function closure(u,e,   f,p) {
    f=func_obj(Fname[u],(u in Length)?Length[u]:Params[u]); Code[f]=u; Captured[f]=e
    if (Async[u] || Generator[u]) {
        Proto[f]=I[R,(Async[u]?"Async":"") (Generator[u]?"Generator":"") "Function.prototype"]
    }
    if (!Strict[u] && !Generator[u] && !Async[u] && FKind[u]=="function") {
        if (!I[R,"Function.caller"]) I[R,"Function.caller"]=native("Function.caller","get caller",0)
        if (!I[R,"Function.arguments"]) I[R,"Function.arguments"]=native("Function.arguments","get arguments",0)
        accessor(f,str("caller"),I[R,"Function.caller"],U,"")
        accessor(f,str("arguments"),I[R,"Function.arguments"],U,"")
    }
    if (Arrow[u]) { ArrowThis[f]=Receiver[FP]; class_capture(f) }
    else if (Generator[u] || (!Async[u] && FKind[u]!~/^(method|get|set|field|static)$/)) {
        p=obj(I[R,Generator[u]?(Async[u]?"AsyncGenerator.prototype":"Generator.prototype"):"Object.prototype"],"Object")
        if (!Generator[u]) define(p,str("constructor"),f,"wc")
        define(f,str("prototype"),p,"w")
    }
    return f
}
function push(v) { S[++SP]=v; Ref[SP]="" }
function read_slot(i,   r,k) {
    if (Ref[i]=="cached") return S[i]
    if (Ref[i]=="raw") {
        r=S[i]; k=raw_prepare(r)
        if (EX || FAULT) return U
        if (PrivName[k]) return class_priv_get(RawBase[r],k)
        return get(RawBase[r],k)
    }
    if (Ref[i]=="super") {
        k=S[i]
        if (T[k]=="object" || T[k]=="function") {
            k=tokey(k); if (EX) return U
            S[i]=k
        }
        return class_super_get(Base[i],k)
    }
    if (Ref[i]=="prop" && PrivName[S[i]]) return class_priv_get(Base[i],S[i])
    if (Ref[i]=="prop") return get(Base[i],S[i])
    if (Ref[i]=="name") return load_cell(Base[i],S[i])
    return S[i]
}
function pop(   i,v) { i=SP; v=read_slot(i); SP=i-1; return v }
function write_slot(i,v,   strict, r,k) {
    strict=frame_strict()
    if (Ref[i]=="raw") {
        r=S[i]; k=raw_prepare(r)
        if (EX || FAULT) return v
        return put(RawBase[r],k,v,strict)
    }
    if (Ref[i]=="super") {
        k=S[i]
        if (T[k]=="object" || T[k]=="function") {
            k=tokey(k); if (EX) return v
            S[i]=k
        }
        return class_super_put(Base[i],k,v,strict)
    }
    if (Ref[i]=="prop" && PrivName[S[i]]) return class_priv_put(Base[i],S[i],v)
    if (Ref[i]=="prop") return put(Base[i],S[i],v,strict)
    if (Ref[i]=="name") return store_cell(Base[i],S[i],v,0,strict)
    return fail("ReferenceError","invalid assignment target")
}
function arg(base,argc,i) { return i<=argc ? S[base+i] : U }
function frame(u,e,self,nt,base,   f) {
    f=++FP; Unit[f]=u; Env[f]=e; Receiver[f]=self; Target[f]=nt
    EvalFn[f]=EvalNT[f]=0
    ReturnSP[f]=base; PC[f]=Start[u]; Realm[f]=R; Handlers[f]=0; Pending[f]=0
    Completion[f]=U; AsyncResult[f]=0; CurrentFn[f]=0; RunningGen[f]=0; GenDelIter[f]=0
    CallArgc[f]=0; FrameArgsObj[f]=0; StrictNow[f]=Strict[u]?1:0
}
function start_call(fn,self,base,argc,nt,ret,tail,    u,e,i,ob,k,v,oldfn,oldr,oldsp,b,f,olde,z) {
    if (T[fn]!="function") return fail("TypeError","not callable")
    if (nt && !isctor(fn)) return fail("TypeError","not a constructor")
    if (ClsDef[fn] && !nt) {
        oldr=R; R=FnRealm[fn]; class_nocall(fn,nt); R=oldr
        return U
    }
    if (Kind[fn]=="Proxy") {
        ob=array()
        for (i=1;i<=argc;i++) append(ob,S[base+i])
        return nt?proxy_construct(fn,ob,nt):proxy_call(fn,self,ob)
    }
    if (BoundFn[fn]) {
        b=SP
        for (i=1;i<=BoundCount[fn];i++) push(BoundArg[fn,i])
        for (i=1;i<=argc;i++) push(S[base+i])
        v=vm_apply(BoundFn[fn],nt?self:BoundThis[fn],b,SP-b,nt==fn?BoundFn[fn]:nt)
        SP=b; return v
    }
    oldr=R; R=FnRealm[fn]
    if (Native[fn]!="") {
        oldfn=ActiveFn; ActiveFn=fn; oldsp=SP
        z=gc_zone_push(1)
        GcNest++
        v=builtin(Native[fn],self,argc,base,nt)
        GcNest--
        gc_zone_pop(z,v)
        SP=oldsp; ActiveFn=oldfn; R=oldr
        return v
    }
    u=Code[fn]
    if (!u) return unsupported("missing function body")
    if (nt) self=ClsDerived[fn]?0:obj(ordinary_proto(nt,"Object.prototype"),"Object")
    else if (Arrow[u]) self=ArrowThis[fn]
    else if (!Strict[u]) self=(self==U || self==NIL ? Global[R] : box(self))
    ob=0
    e=env_alloc(Captured[fn])
    if (SelfBind[u]) {
        bind(e,str(Fname[u]),"self",fn)
        olde=e; e=env_alloc(olde)
    }
    if (ParamExprs[u]) {
        VarScope[e]=1
        olde=e; e=env_alloc(olde)
    } else VarScope[e]=1
    if (PNames[u] && !Simple[u]) {
        for (i=1;i<=PNames[u];i++) bind(e,str(PName[u,i]),"param",0)
    } else for (i=1;i<=Params[u];i++) {
        k=ParamKey[u,i]
        if (!k) { k=str(Param[u,i]); ParamKey[u,i]=k }
        if (!((e,k) in Binding)) EnvKey[e,++EnvN[e]]=k
        Binding[e,k]="param"
        Cell[e,k]=(i<=argc ? S[base+i] : U)
    }
    if ((UsesArgs[u] || UsesEval[u]) && !Arrow[u] && !((e,str("arguments")) in Binding)) {
        ob=obj(I[R,"Object.prototype"],"Arguments")
        for (i=1;i<=argc;i++) define(ob,str(i-1 ""),S[base+i],"wec")
        define(ob,str("length"),num(argc),"wc")
        if (!Strict[u] && Simple[u]) {
            define(ob,str("callee"),fn,"wc")
            ArgEnv[ob]=e
            for (i=Params[u];i>=1;i--) {
                k=str(Param[u,i])
                if (i<=argc && !Mapped[e,k]) ArgBinding[ob,str(i-1 "")]=k
                Mapped[e,k]=1
            }
        } else {
            v=I[R,"ThrowTypeError"]
            accessor(ob,str("callee"),v,v,"")
        }
        define(ob,W["iterator"],get(I[R,"Array.prototype"],str("values")),"wc")
        bind(e,str("arguments"),"var",ob)
    }
    if (tail && !Generator[u]) { ret=ReturnSP[FP]; FP-- }
    f=++FP; Unit[f]=u; Env[f]=e; Receiver[f]=self; Target[f]=nt
    EvalFn[f]=EvalNT[f]=0
    ReturnSP[f]=ret; PC[f]=Start[u]; Realm[f]=R; Handlers[f]=0; Pending[f]=0
    Completion[f]=U; AsyncResult[f]=0; CurrentFn[f]=fn; RunningGen[f]=0; GenDelIter[f]=0
    FrameArgsObj[f]=ob; StrictNow[f]=Strict[u]?1:0
    if (!Strict[u] && !Generator[u] && !Async[u] && FKind[u]=="function") {
        CallArgc[f]=argc
        for (i=1;i<=argc;i++) CallArg[f,i]=S[base+i]
    } else CallArgc[f]=0
    if (ClsDef[fn]) class_enter(fn,e,self,nt)
    if (Async[u] && !Generator[u]) AsyncResult[f]=promise_new()
    if (!Simple[u] || DefaultCtor[u]) {
        ActualN[e]=argc
        for (i=1;i<=argc;i++) Actual[e,i]=S[base+i]
    }
    if (!ParamExprs[u] && Decls[u]) instantiate(u,e)
    SP=ret
    return 0
}
function invoke(fn,self,argc,a,b,c,d,    base,v) {
    base=SP
    if (argc>0) push(a)
    if (argc>1) push(b)
    if (argc>2) push(c)
    if (argc>3) push(d)
    v=vm_apply(fn,self,base,argc,0); SP=base
    return v
}
function vm_apply(fn,self,base,argc,nt,    depth,v,oldr,oldsp,z) {
    depth=FP; oldr=R; oldsp=SP
    z=gc_zone_push(0)
    GcNest++
    v=start_call(fn,self,base,argc,nt,SP,0)
    if (!v && !FAULT) v=vm_loop(depth)
    GcNest--
    gc_zone_pop(z,v)
    R=oldr; SP=oldsp
    return v
}
function js_run(u,realm,    e,v,oldr) {
    oldr=R; R=realm
    ScriptRoot[SrcId[u]]=u
    if (ModuleEnv[u]) {
        if (ModuleState[u]>=2) { R=oldr; return ModuleEvalP[u]?ModuleEvalP[u]:U }
        ModuleState[u]=2; ModuleStatus[u]=2; e=ModuleEnv[u]
        ModuleVisiting[u]=1
        v=run_dependencies(u,realm)
        delete ModuleVisiting[u]
        if (!EX && !FAULT && !v) v=js_body(u,e)
        if (EX || FAULT) {
            if (EX) ModuleStatus[u]=4
        } else if (isobj(v) && Kind[v]=="Promise") {
            if (!ModuleEvalP[u]) ModuleEvalP[u]=v
            ModuleStatus[u]=3
            module_watch(u,ModuleEvalP[u])
        } else ModuleStatus[u]=4
    } else {
        e=RootEnv[realm]; instantiate(u,e)
        if (!EX && !FAULT) v=js_body(u,e)
    }
    R=oldr
    return v?v:U
}
function js_body(u,e,   depth) {
    depth=FP
    frame(u,e,ModuleEnv[u]?U:Global[R],0,SP)
    if (HasTLA[u]) AsyncResult[FP]=promise_new()
    return vm_loop(depth)
}
function vm_return(v,   p) {
    p=AsyncResult[FP]
    if (p) {
        if (EX) { v=EX; EX=0; promise_settle(p,1,v) }
        else promise_resolve_into(p,v)
        v=p
    } else if (Target[FP] && !EX) {
        R=Realm[FP-1]
        v=class_ctor_result(v)
    }
    SP=ReturnSP[FP--]; R=Realm[FP]
    return v
}
function trap(   h,c,x) {
    while (Handlers[FP]) {
        h=Handlers[FP]--; SP=CatchSP[FP,h]; Env[FP]=CatchEnv[FP,h]
        c=CatchPC[FP,h]; x=FinallyPC[FP,h]
        if (c) { PC[FP]=c; push(EX); EX=0; return 1 }
        if (x) { PC[FP]=x; push(completion("throw",EX)); EX=0; return 1 }
    }
    return 0
}
function completion(kind,value,   rec) {
    rec=alloc("completion"); AbruptKind[rec]=kind; AbruptVal[rec]=value
    return rec
}
function vm_construct(fn,nt,argc,a,b,c,d,    base,v) {
    base=SP
    if (argc>0) push(a)
    if (argc>1) push(b)
    if (argc>2) push(c)
    if (argc>3) push(d)
    v=vm_apply(fn,U,base,argc,nt); SP=base
    return v
}
# Await and yield share a suspended activation, independent of caller stack depth.
function save_activation(p,   i,j,h) {
    SavePC[p]=PC[FP]; SaveUnit[p]=Unit[FP]; SaveEnv[p]=Env[FP]; SaveThis[p]=Receiver[FP]
    SaveFn[p]=CurrentFn[FP]; SavePending[p]=Pending[FP]; SaveH[p]=Handlers[FP]
    for (h=1;h<=Handlers[FP];h++) {
        SaveCatch[p,h]=CatchPC[FP,h]; SaveFinal[p,h]=FinallyPC[FP,h]
        SaveCatchSP[p,h]=CatchSP[FP,h]-ReturnSP[FP]; SaveCatchEnv[p,h]=CatchEnv[FP,h]
    }
    SaveN[p]=SP-ReturnSP[FP]
    for (j=1;j<=SaveN[p];j++) {
        i=ReturnSP[FP]+j
        SaveVal[p,j]=S[i]; SaveRef[p,j]=Ref[i]; SaveBase[p,j]=Base[i]
    }
}
function vm_suspend(v,   p,yes,no,awaited) {
    awaited=promise_resolve(v)
    if (EX || FAULT) {
        delegate_rejected()
        return U
    }
    p=AsyncResult[FP]
    if (RunningGen[FP]) {
        p=RunningGen[FP]; GenState[p]="awaiting"
    } else if (!p) p=promise_new()
    save_activation(p)
    yes=native("resume","",1); no=native("rejectResume","",1)
    ResumeFor[yes]=ResumeFor[no]=p
    promise_then(awaited,yes,no)
    SP=ReturnSP[FP--]; R=Realm[FP]
    return p
}
function restore_activation(p,   j,h) {
    frame(SaveUnit[p],SaveEnv[p],SaveThis[p],0,SP)
    PC[FP]=SavePC[p]; CurrentFn[FP]=SaveFn[p]
    Pending[FP]=SavePending[p]; Handlers[FP]=SaveH[p]
    for (h=1;h<=Handlers[FP];h++) {
        CatchPC[FP,h]=SaveCatch[p,h]; FinallyPC[FP,h]=SaveFinal[p,h]
        CatchSP[FP,h]=SaveCatchSP[p,h]+SP; CatchEnv[FP,h]=SaveCatchEnv[p,h]
    }
    for (j=1;j<=SaveN[p];j++) {
        push(SaveVal[p,j]); Ref[SP]=SaveRef[p,j]; Base[SP]=SaveBase[p,j]
    }
}
function delegate_rejected(   r,g) {
    g=RunningGen[FP]
    if (g && Op[PC[FP]]=="YIELDRES") {
        r=S[SP]
        if (IterSync[r] && !ItPendDone[r] && GenReceived[g]!="return") it_close_quiet(r)
        delete GenReceived[g]
    }
}
function vm_resume(fn,v,rejected,   p,depth) {
    p=ResumeFor[fn]; depth=FP
    restore_activation(p)
    if (GenState[p]=="awaiting") { GenState[p]="running"; RunningGen[FP]=p }
    else AsyncResult[FP]=p
    if (Disposing[Env[FP]]) {
        DisposeRejected[Env[FP]]=rejected
        push(v)
    } else if (rejected) { EX=v; delegate_rejected() }
    else push(v)
    v=vm_loop(depth)
    if (RunningAsync[p] && GenState[p]!="awaiting") {
        if (GenState[p]=="running") GenState[p]="done"
        async_gen_finish(p,gen_result(v,GenState[p]=="done"))
        async_gen_drain(p)
    }
    return U
}
# An injected return bypasses catches, but must execute each enclosing
# finally, iterator close and resource disposal before completing.
function generator_return(v,    h) {
    while (Handlers[FP]) {
        h=Handlers[FP]--
        if (FinallyPC[FP,h]) {
            SP=CatchSP[FP,h]; Env[FP]=CatchEnv[FP,h]
            PC[FP]=FinallyPC[FP,h]; push(completion("return",v))
            return 0
        }
    }
    return vm_return(v)
}
function delegate_call(g,r,v,    action,fn,objid,result) {
    delete GenMissingReturn[g]
    action=GenReceived[g]; objid=IterObj[r]
    if (action=="" || action=="next") fn=IterNext[r]
    else {
        fn=get(objid,str(action))
        if (EX) return U
        if (fn==U || fn==NIL) {
            if (action=="return") {
                if (IterSync[r]) { ItPendDone[r]=1; return v }
                if (Async[SaveUnit[g]]) { GenMissingReturn[g]=1; return v }
                return gen_result(v,1)
            }
            iter_close(r)
            return fail("TypeError","delegated iterator has no throw method")
        }
    }
    result=invoke(fn,objid,1,v)
    if (EX) return U
    if (IterSync[r]) {
        if (!isobj(result)) return fail("TypeError","invalid iterator result")
        ItPendDone[r]=truth(get(result,str("done")))
        if (!EX) result=get(result,str("value"))
    }
    return result
}
function generator_delegate_direct(gOut,r,value,    objid,fn,act,ok,state,depth) {
    if (Async[SaveUnit[gOut]]) return -1
    objid=IterObj[r]
    if (!GenState[objid] || !(objid in SaveUnit) || Async[SaveUnit[objid]]) return -1
    act=GenReceived[gOut]; if (act=="") act="next"
    if (act=="next") fn=IterNext[r]
    else {
        fn=get(objid,str(act))
        if (EX) return 0
    }
    ok=0
    if (act=="next" && Native[fn]=="Generator.next") ok=1
    else if (act=="throw" && Native[fn]=="Generator.throw") ok=1
    else if (act=="return" && Native[fn]=="Generator.return") ok=1
    if (!ok) return -1
    state=GenState[objid]
    if (!state || state=="running" || state=="awaiting") {
        fail("TypeError","invalid generator state"); return 0
    }
    if (state=="start" && act!="next") state=GenState[objid]="done"
    if (state=="done") {
        if (act=="throw") { EX=value; return 0 }
        GenStepVal=gen_result(act=="return"?value:U,1); return 1
    }
    depth=FP
    restore_activation(objid)
    RunningGen[FP]=objid; GenDelIter[FP]=r; GenState[objid]="running"
    if (state!="start" && Op[PC[FP]]=="YIELDSTAR") { GenReceived[objid]=act; push(value) }
    else if (act=="throw") EX=value
    else if (act=="return") {
        GenStepVal=generator_return(value)
        if (FP==depth) { GenState[objid]="done"; GenStepVal=gen_result(GenStepVal,1); return 1 }
    } else if (state!="start") push(value)
    return 0
}
function generator_step(g,action,value,    state,out,depth,v) {
    state=GenState[g]
    if (!state || state=="running") return fail("TypeError","invalid generator state")
    if (state=="start" && action!="next") state=GenState[g]="done"
    if (state=="done") {
        if (action=="throw") { EX=value; return U }
        v=action=="return"?value:U
    } else {
        depth=FP; restore_activation(g); RunningGen[FP]=g; GenState[g]="running"
        if (state!="start" && Op[PC[FP]]=="YIELDSTAR") {
            GenReceived[g]=action; push(value)
        } else if (action=="throw") EX=value
        else if (action=="return") v=generator_return(value)
        else if (state!="start") push(value)
        if (FP>depth) v=vm_loop(depth)
        if (GenState[g]=="running") GenState[g]="done"
    }
    if (GenState[g]=="awaiting") return U
    if (GenRaw[g]) { delete GenRaw[g]; return v }
    return gen_result(v,GenState[g]=="done")
}
function gen_result(v,done,   out) {
    out=obj(I[R,"Object.prototype"],"Object")
    define(out,str("value"),v,"wec"); define(out,str("done"),bool(done),"wec")
    return out
}
function async_gen_request(g,action,value,   p,i) {
    p=promise_new()
    if (!Async[SaveUnit[g]]) {
        promise_settle(p,1,js_error("TypeError",str("invalid async generator receiver")))
        return p
    }
    i=++GenTail[g]; GenPromise[g,i]=p; GenAction[g,i]=action; GenValue[g,i]=value
    if (!RunningAsync[g]) async_gen_drain(g)
    return p
}
function async_gen_finish(g,v,    i,p) {
    i=++GenHead[g]; p=GenPromise[g,i]
    delete GenPromise[g,i]; delete GenAction[g,i]; delete GenValue[g,i]
    if (EX) { v=EX; EX=0; promise_settle(p,1,v) }
    else promise_resolve_into(p,v)
    RunningAsync[g]=0
}
function async_gen_returned(fn,bad,v,   g,i) {
    g=GenReturning[fn]; i=GenHead[g]+1
    GenAction[g,i]=bad?"throw":"returned"; GenValue[g,i]=v
    async_gen_drain(g)
    return U
}
function async_gen_drain(g,   i,v,action,yes,no,p) {
    while (GenHead[g]<GenTail[g] && !FAULT) {
        i=GenHead[g]+1; RunningAsync[g]=1
        action=GenAction[g,i]
        if (action=="return") {
            p=promise_resolve(GenValue[g,i])
            if (!EX) {
                yes=native("gen.returned","",1); no=native("gen.failed","",1)
                GenReturning[yes]=GenReturning[no]=g
                promise_then(p,yes,no)
                return
            }
            GenValue[g,i]=EX; EX=0; action="throw"
        }
        v=generator_step(g,action=="returned"?"return":action,GenValue[g,i])
        if (GenState[g]=="awaiting") return
        async_gen_finish(g,v)
    }
}
function vm_loop(depth,    pc,op,a,b,v,w,i,j,k,t,h,e,fn,self,tail,ret,rr,oe,ki,kb,kk,iv,iv2,be,ie,ve) {
    while (FP>depth && !FAULT) {
        if (NID>GcLimit || GcObjN-GcSurv>=GcTrig || GcEnvN-GcEnvSurv>=GcTrig || GcBufPending>GcBufTrig) gc_checkpoint()
        if (EX) {
            if (trap()) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(U)
            if (j) GenState[i]="done"
            if (FP==depth) return v
            if (!EX) push(v)
            continue
        }
        pc=PC[FP]++; op=Op[pc]; a=A[pc]; b=B[pc]; ERRLINE=Line[pc]
        StrictNow[FP]=((Strict[Unit[FP]] || StrictPC[pc]) ? 1 : 0)
        if (op=="PUSH") { SP++; S[SP]=a; Ref[SP]=""; continue }
        else if (op=="CMPVVJ" || op=="CMPVCJ" || op=="CMPCVJ") {
            e=Env[FP]
            if (op=="CMPVVJ" || op=="CMPVCJ") {
                if (X1[pc] in v_su) k=v_su[X1[pc]]; else k=str(X1[pc])
                if (CBase[pc,1]==e && CEpoch[pc,1]==BindEpoch) {
                    h=CLoc[pc,1]
                    v=h ? Cell[h,k] : 0
                } else {
                    h=e; v=0
                    while (h) {
                        if (WithObj[h] || EnvGlobal[h]) break
                        t=((h,k) in Binding) ? Binding[h,k] : ""
                        if (t!="") {
                            v=Cell[h,k]
                            if (v) { CBase[pc,1]=e; CEpoch[pc,1]=BindEpoch; CLoc[pc,1]=h }
                            break
                        }
                        h=Outer[h]
                    }
                }
                if (v) {
                    if (op=="CMPVCJ") w=X2[pc]
                    else {
                        if (X2[pc] in v_su) kb=v_su[X2[pc]]; else kb=str(X2[pc])
                        if (CBase[pc,2]==e && CEpoch[pc,2]==BindEpoch) {
                            h=CLoc[pc,2]
                            w=h ? Cell[h,kb] : 0
                        } else {
                            h=e; w=0
                            while (h) {
                                if (WithObj[h] || EnvGlobal[h]) break
                                t=((h,kb) in Binding) ? Binding[h,kb] : ""
                                if (t!="") {
                                    w=Cell[h,kb]
                                    if (w) { CBase[pc,2]=e; CEpoch[pc,2]=BindEpoch; CLoc[pc,2]=h }
                                    break
                                }
                                h=Outer[h]
                            }
                        }
                    }
                    if (w) {
                        if (T[v]=="number" && T[w]=="number") {
                            if (b=="===") i=(v!=NAN && w!=NAN && N[v]==N[w])
                            else if (b=="!==") i=!(v!=NAN && w!=NAN && N[v]==N[w])
                            else if (b=="<") i=(v!=NAN && w!=NAN && N[v]<N[w])
                            else if (b=="<=") i=(v!=NAN && w!=NAN && N[v]<=N[w])
                            else if (b==">") i=(v!=NAN && w!=NAN && N[v]>N[w])
                            else if (b==">=") i=(v!=NAN && w!=NAN && N[v]>=N[w])
                            else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
                        } else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
                        if (X3[pc]) { if (i) PC[FP]=a }
                        else if (!i) PC[FP]=a
                        continue
                    }
                }
            } else {
                if (X2[pc] in v_su) kb=v_su[X2[pc]]; else kb=str(X2[pc])
                if (CBase[pc,2]==e && CEpoch[pc,2]==BindEpoch) {
                    h=CLoc[pc,2]
                    w=h ? Cell[h,kb] : 0
                } else {
                    h=e; w=0
                    while (h) {
                        if (WithObj[h] || EnvGlobal[h]) break
                        t=((h,kb) in Binding) ? Binding[h,kb] : ""
                        if (t!="") {
                            w=Cell[h,kb]
                            if (w) { CBase[pc,2]=e; CEpoch[pc,2]=BindEpoch; CLoc[pc,2]=h }
                            break
                        }
                        h=Outer[h]
                    }
                }
                if (w) {
                    v=X1[pc]
                    rr=binary(b,v,w)
                    if (EX) continue
                    if (X3[pc]) { if (truth(rr)) PC[FP]=a }
                    else if (!truth(rr)) PC[FP]=a
                    continue
                }
            }
            if (op=="CMPVVJ" || op=="CMPVCJ") {
                fn=X1[pc]
                if (fn in v_su) k=v_su[fn]; else k=str(fn)
                e=Env[FP]; v=""
                if (!WithObj[e]) {
                    v=Cell[e,k]
                    if (v=="") {
                        if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) v=Cell[h,k] }
                    }
                }
                if (v=="" || v==0) {
                    oe=WithObj[e]
                    t=((e,k) in Binding) ? Binding[e,k] : ""
                    if (oe || !t) {
                        h=Outer[e]
                        if (!oe && !EnvGlobal[e] && h && !WithObj[h] && ((h,k) in Binding)) e=h
                        else e=resolve(e,k)
                        oe=WithObj[e]
                        t=((e,k) in Binding) ? Binding[e,k] : ""
                    }
                    if (EX) continue
                    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                        v=Cell[e,k]
                        if (!v) { fail("ReferenceError","uninitialized " text(k)); continue }
                    } else { v=load_cell(e,k); if (EX) continue }
                }
            }
            if (op=="CMPVCJ") { w=X2[pc] }
            else {
                fn=(op=="CMPVVJ") ? X2[pc] : X2[pc]
                if (fn in v_su) k=v_su[fn]; else k=str(fn)
                e=Env[FP]; w=""
                if (!WithObj[e]) {
                    w=Cell[e,k]
                    if (w=="") {
                        if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) w=Cell[h,k] }
                    }
                }
                if (w=="" || w==0) {
                    oe=WithObj[e]
                    t=((e,k) in Binding) ? Binding[e,k] : ""
                    if (oe || !t) {
                        h=Outer[e]
                        if (!oe && !EnvGlobal[e] && h && !WithObj[h] && ((h,k) in Binding)) e=h
                        else e=resolve(e,k)
                        oe=WithObj[e]
                        t=((e,k) in Binding) ? Binding[e,k] : ""
                    }
                    if (EX) continue
                    if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                        w=Cell[e,k]
                        if (!w) { fail("ReferenceError","uninitialized " text(k)); continue }
                    } else { w=load_cell(e,k); if (EX) continue }
                }
                if (op=="CMPCVJ") v=X1[pc]
            }
            if (T[v]=="number" && T[w]=="number") {
                if (b=="===") i=v_numeq(v,w)
                else if (b=="!==") i=!v_numeq(v,w)
                else if (b=="<") i=(v!=NAN && w!=NAN && N[v]<N[w])
                else if (b=="<=") i=(v!=NAN && w!=NAN && N[v]<=N[w])
                else if (b==">") i=(v!=NAN && w!=NAN && N[v]>N[w])
                else if (b==">=") i=(v!=NAN && w!=NAN && N[v]>=N[w])
                else { rr=binary(b,v,w); if (EX) continue; i=truth(rr) }
            } else {
                rr=binary(b,v,w); if (EX) continue; i=truth(rr)
            }
            if (X3[pc]) { if (i) PC[FP]=a }
            else if (!i) PC[FP]=a
            continue
        }
        else if (op=="SETIVAR") {
            e=Env[FP]
            if (!WithObj[e] && !(b && (a==b || X1[pc]==b || a==X1[pc]))) {
                if (a in v_su) ki=v_su[a]; else ki=str(a)
                if (X1[pc] in v_su) kb=v_su[X1[pc]]; else kb=str(X1[pc])
                be=vm_lex_pc(pc,1,e,ki); ie=vm_lex_pc(pc,2,e,kb)
                if (be && ie) {
                    fn=Cell[be,ki]; iv=Cell[ie,kb]
                    if (fn && T[fn]=="object" && Kind[fn]=="Array" && !FrozenExt[fn] &&
                        Proto[fn]==I[R,"Array.prototype"] && Proto[Proto[fn]]==I[R,"Object.prototype"] &&
                        !ObHasIx[Proto[fn]] && !ObHasIx[I[R,"Object.prototype"]] &&
                        iv && T[iv]=="number") {
                        tv=Binding[ie,kb]
                        if (tv=="param" || tv=="let" || tv=="var" || tv=="function" || tv=="catch") {
                            if (X2[pc]) {
                                iv2=N[iv]+((X2[pc]%2)?1:-1)
                                if (iv2==0 || iv2!=iv2 || iv2>v_max || iv2< -v_max) iv2=num(iv2)
                                else if (iv2>=-65536 && iv2<65536 && iv2==int(iv2)) {
                                    h=iv2+65536
                                    if (h in v_numc) iv2=v_numc[h]
                                    else { NID++; T[NID]="number"; N[NID]=iv2; v_numc[h]=NID; iv2=NID }
                                } else { NID++; T[NID]="number"; N[NID]=iv2; iv2=NID }
                                self=(X2[pc]>=2)?iv:iv2
                            } else { iv2=iv; self=iv }
                            if (T[self]=="number" && self!=NZERO) {
                                ix=N[self]
                                if (ix==int(ix) && ix>=0 && ix<4294967295) {
                                    if (b) {
                                        if (b in v_su) kk=v_su[b]; else kk=str(b)
                                        ve=vm_lex_pc(pc,3,e,kk)
                                        if (ve) rr=Cell[ve,kk]; else rr=""
                                    } else rr=X3[pc]
                                    if (!b || rr!="") {
                                        kk=ObIxKey[ix]
                                        if (!kk) kk=ob_ixkey(ix)
                                        if ((fn,kk) in Attr) {
                                            if (!index(Attr[fn,kk],"a") && index(Attr[fn,kk],"w")) {
                                                if (X2[pc]) Cell[ie,kb]=iv2
                                                Prop[fn,kk]=rr
                                                continue
                                            }
                                        } else if (!(ALRO[fn] && ix>=ALen[fn])) {
                                            if (X2[pc]) Cell[ie,kb]=iv2
                                            ObN[fn]++; ObK[fn,ObN[fn]]=kk; ObPos[fn,kk]=ObN[fn]
                                            Attr[fn,kk]="-wec"; Prop[fn,kk]=rr; ObHasIx[fn]=1
                                            if (!ALRO[fn] && ix>=ALen[fn]) ALen[fn]=ix+1
                                            continue
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            fn=vm_nameval(a)
            if (EX) continue
            if (X2[pc]) self=vm_updateval(X1[pc],X2[pc])
            else self=vm_nameval(X1[pc])
            if (EX) continue
            tail=0
            if (T[self]=="object" || T[self]=="function") tail=1
            else if (T[self]!="string" && T[self]!="symbol") {
                self=tokey(self); if (EX) continue
            }
            if (b) rr=vm_nameval(b)
            else rr=X3[pc]
            if (EX) continue
            if (tail) {
                if (fn==U || fn==NIL) { fail("TypeError","Cannot read properties of " (fn==U?"undefined":"null")); continue }
                self=tokey(self); if (EX) continue
            }
            put(fn,self,rr,frame_strict())
            continue
        }
        else if (op=="GETVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v!="") {
                    if (v) { SP++; S[SP]=v; Ref[SP]=""; continue }
                } else if (!EnvGlobal[e]) {
                    h=Outer[e]
                    if (h && !WithObj[h]) {
                        v=Cell[h,k]
                        if (v!="") { if (v) { SP++; S[SP]=v; Ref[SP]=""; continue } }
                    }
                }
            }
            oe=WithObj[e]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (oe || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
                oe=WithObj[e]
                t=((e,k) in Binding) ? Binding[e,k] : ""
            }
            if (!oe && (t=="param" || t=="let" || t=="const" || t=="var" || t=="function")) {
                v=Cell[e,k]
                SP++; Ref[SP]=""
                if (!v) { fail("ReferenceError","uninitialized " text(k)); S[SP]=U }
                else S[SP]=v
            } else { v=load_cell(e,k); SP++; S[SP]=v; Ref[SP]="" }
            continue
        } else if (op=="NAME") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            SP++; S[SP]=k; Ref[SP]="name"; e=Env[FP]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (WithObj[e] || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
            }
            Base[SP]=e
            continue
        }
        if (op=="JMP") { PC[FP]=a; continue }
        if (op=="BINARY") {
            w=pop(); v=pop()
            if (T[v]=="number" && T[w]=="number") {
                if (a=="===") push(bool(v_numeq(v,w)))
                else if (a=="!==") push(bool(!v_numeq(v,w)))
                else if (a=="<") push(bool(v!=NAN && w!=NAN && N[v]<N[w]))
                else if (a=="<=") push(bool(v!=NAN && w!=NAN && N[v]<=N[w]))
                else if (a==">") push(bool(v!=NAN && w!=NAN && N[v]>N[w]))
                else if (a==">=") push(bool(v!=NAN && w!=NAN && N[v]>=N[w]))
                else if (a=="+") push(num(N[v]+N[w]))
                else if (a=="-") push(num(N[v]-N[w]))
                else push(binary(a,v,w))
            } else push(binary(a,v,w))
            continue
        }
        if (op=="UPDATEVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]; v=""
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v=="") {
                    if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") e=h } }
                }
            }
            if (v!="" && v && T[v]=="number") {
                t=Binding[e,k]
                if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
                    iv=N[v]+((b%2)?1:-1)
                    if (iv==0 || iv!=iv || iv>v_max || iv< -v_max) w=num(iv)
                    else if (iv>=-65536 && iv<65536 && iv==int(iv)) {
                        h=iv+65536
                        if (h in v_numc) w=v_numc[h]
                        else { NID++; T[NID]="number"; N[NID]=iv; v_numc[h]=NID; w=NID }
                    } else { NID++; T[NID]="number"; N[NID]=iv; w=NID }
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                    continue
                }
            }
        }
        if (op=="JF") {
            v=pop()
            if (T[v]=="number") { if (v==NAN || N[v]==0) PC[FP]=a }
            else if (!truth(v)) PC[FP]=a
            continue
        }
        if (op=="JT") {
            v=pop()
            if (T[v]=="number") { if (v!=NAN && N[v]!=0) PC[FP]=a }
            else if (truth(v)) PC[FP]=a
            continue
        }
        if (op=="POP") { pop(); continue }
        if (op=="DROP") { SP--; continue }
        if (op=="DUP") {
            i=SP++; S[SP]=S[i]; Ref[SP]=Ref[i]; Base[SP]=Base[i]
            continue
        }
        if (op=="SWAP") {
            i=SP-1; v=S[i]; S[i]=S[SP]; S[SP]=v
            v=Ref[i]; Ref[i]=Ref[SP]; Ref[SP]=v
            v=Base[i]; Base[i]=Base[SP]; Base[SP]=v
            continue
        }
        if (op=="SETCV") { Completion[FP]=pop(); continue }
        if (op=="SCOPE") { Env[FP]=new_env(Env[FP]); continue }
        if (op=="UNSCOPE") { Env[FP]=Outer[Env[FP]]; continue }
        if (op=="RET") {
            v=pop()
            if (EX) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(v)
            if (j) { GenState[i]="done"; push(gen_result(v,1)); continue }
            if (FP==depth) return v
            push(v)
            continue
        }
        if (op=="THIS") push(class_this())
        else if (op=="NEWTARGET") push(class_newtarget())
        else if (op=="PROP") {
            k=S[SP]; if (Ref[SP]!="") k=read_slot(SP); SP--
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            if (T[k]=="object" || T[k]=="function") {
                rr=alloc("rawref"); RawBase[rr]=v; RawKeyVal[rr]=k; RawKeyId[rr]=0; RawReady[rr]=0
                SP++; S[SP]=rr; Ref[SP]="raw"
            }             else {
                if (T[k]!="string" && T[k]!="symbol") {
                    if (!(T[k]=="number" && (Kind[v]=="TypedArray" || T[v]=="string"))) k=tokey(k)
                }
                SP++; S[SP]=k; Ref[SP]="prop"; Base[SP]=v
            }
        } else if (op=="GET") { if (Ref[SP]!="") S[SP]=read_slot(SP); Ref[SP]="" }
        else if (op=="SET") {
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            write_slot(SP,v); SP--; SP++; S[SP]=v; Ref[SP]=""
        }
        else if (op=="INIT") {
            v=S[SP]; if (Ref[SP]!="") v=read_slot(SP); SP--
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=resolve(Env[FP],k)
            if (!e) bind(Env[FP],k,"let",v)
            else store_cell(e,k,v,1,frame_strict())
        } else if (op=="UPDATEVAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]; v=""
            if (!WithObj[e]) {
                v=Cell[e,k]
                if (v=="") {
                    if (!EnvGlobal[e]) { h=Outer[e]; if (h && !WithObj[h]) { v=Cell[h,k]; if (v!="") e=h } }
                }
            } else v=""
            if (v!="" && v && T[v]=="number") {
                t=Binding[e,k]
                if (t=="param" || t=="let" || t=="var" || t=="function" || t=="catch") {
                    w=num(N[v]+((b%2)?1:-1))
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                    continue
                }
            }
            e=Env[FP]; oe=WithObj[e]
            t=((e,k) in Binding) ? Binding[e,k] : ""
            if (oe || !t) {
                oe=Outer[e]
                if (!WithObj[e] && !EnvGlobal[e] && oe && !WithObj[oe] && ((oe,k) in Binding)) e=oe
                else e=resolve(e,k)
                oe=WithObj[e]
                t=((e,k) in Binding) ? Binding[e,k] : ""
            }
            if (!oe && (t=="param" || t=="let" || t=="var" || t=="function")) {
                v=Cell[e,k]
                if (v) {
                    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                    else {
                        if (T[v]!="bigint") v=tonum(v)
                        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                    }
                    if (!EX) {
                        Cell[e,k]=w
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                } else {
                    v=load_cell(e,k)
                    if (!EX) {
                        if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                        else {
                            if (T[v]!="bigint") v=tonum(v)
                            w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                        }
                        if (!EX) store_cell(e,k,w,0,frame_strict())
                        if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                    }
                }
            } else {
                v=load_cell(e,k)
                if (!EX) {
                    if (T[v]=="number") w=num(N[v]+((b%2)?1:-1))
                    else {
                        if (T[v]!="bigint") v=tonum(v)
                        w=binary((b%2)?"+":"-",v,T[v]=="bigint"?big_parse("1"):num(1))
                    }
                    if (!EX) store_cell(e,k,w,0,frame_strict())
                    if (b<4) { SP++; S[SP]=(b>=2)?v:w; Ref[SP]="" }
                }
            }
        } else if (op=="UPDATE") {
            v=read_slot(SP)
            if (T[v]=="number") w=num(N[v]+a)
            else {
                if (T[v]!="bigint") v=tonum(v)
                w=binary(a<0?"-":"+",v,T[v]=="bigint"?big_parse("1"):num(1))
            }
            write_slot(SP,w); SP--; push(b?v:w)
        } else if (op=="TYPEOF") {
            if (Ref[SP]=="name" && !Base[SP]) { SP--; push(str("undefined")) }
            else push(unary("typeof",pop()))
        } else if (op=="DELETE") {
            v=1
            if (Ref[SP]=="super") v=class_super_delete()
            else if (Ref[SP]=="raw") {
                rr=S[SP]; k=raw_prepare(rr)
                if (!EX && !FAULT) v=remove(RawBase[rr],k,frame_strict())
                else v=0
            }
            else if (Ref[SP]=="prop") v=remove(Base[SP],S[SP],frame_strict())
            else if (Ref[SP]=="name" && Base[SP]) {
                e=Base[SP]; k=S[SP]
                if (WithObj[e]) v=remove(WithObj[e],k,0)
                else if ((e,k) in Binding && Binding[e,k]!="") {
                    if (Binding[e,k]=="global") {
                        v=EnvGlobal[e] && remove(EnvGlobal[e],k,0)
                        if (v && !own(EnvGlobal[e],k)) delete_binding(e,k)
                    } else if (Deletable[e,k]) { delete_binding(e,k); v=1 }
                    else v=0
                } else v=EnvGlobal[e] && remove(EnvGlobal[e],k,0)
            }
            SP--; push(bool(v))
        } else if (op=="DUP") {
            i=SP++; S[SP]=S[i]; Ref[SP]=Ref[i]; Base[SP]=Base[i]
        } else if (op=="SWAP") {
            i=SP-1; v=S[i]; S[i]=S[SP]; S[SP]=v
            v=Ref[i]; Ref[i]=Ref[SP]; Ref[SP]=v
            v=Base[i]; Base[i]=Base[SP]; Base[SP]=v
        } else if (op=="POP") pop()
        else if (op=="DROP") SP--
        else if (op=="EXCLUDE") append(S[SP-2],S[SP])
        else if (op=="SETCV") Completion[FP]=pop()
        else if (op=="GETCV") push(Completion[FP])
        else if (op=="PICK") {
            i=SP-a; push(S[i]); Base[SP]=Base[i]; Ref[SP]=Ref[i]
        } else if (op=="TOSTR") push(tostr(pop()))
        else if (op=="TOKEY") push(tokey(pop()))
        else if (op=="JNUND") { if (pop()!=U) PC[FP]=a }
        else if (op=="JNNULL") { v=pop(); if (v!=U && v!=NIL) PC[FP]=a }
        else if (op=="OPT" || op=="PRECALL") {
            rr=(Ref[SP]=="raw") ? S[SP] : 0
            v=read_slot(SP)
            if (op=="OPT" && (v==U || v==NIL)) { SP--; PC[FP]=a }
            else {
                if (rr) { Base[SP]=RawBase[rr]; Ref[SP]="prop" }
                if (Ref[SP]=="super") { Base[SP]=class_super_self(Base[SP]); Ref[SP]="prop" }
                if (Ref[SP]=="name" && WithObj[Base[SP]]) {
                    Base[SP]=WithObj[Base[SP]]; Ref[SP]="prop"
                }
                S[SP]=v
                Ref[SP]=(Ref[SP]=="prop" || Ref[SP]=="cached"?"cached":"")
            }
        }
        else if (op=="UNARY") push(unary(a,pop()))
        else if (op=="BINARY") {
            w=pop(); v=pop()
            if (T[v]=="number" && T[w]=="number") {
                if (a=="===") push(bool(v_numeq(v,w)))
                else if (a=="!==") push(bool(!v_numeq(v,w)))
                else if (a=="<") push(bool(v!=NAN && w!=NAN && N[v]<N[w]))
                else if (a=="<=") push(bool(v!=NAN && w!=NAN && N[v]<=N[w]))
                else if (a==">") push(bool(v!=NAN && w!=NAN && N[v]>N[w]))
                else if (a==">=") push(bool(v!=NAN && w!=NAN && N[v]>=N[w]))
                else if (a=="+") push(num(N[v]+N[w]))
                else if (a=="-") push(num(N[v]-N[w]))
                else push(binary(a,v,w))
            } else push(binary(a,v,w))
        }
        else if (op=="JMP") PC[FP]=a
        else if (op=="JF") {
            v=pop()
            if (T[v]=="number") { if (v==NAN || N[v]==0) PC[FP]=a }
            else if (!truth(v)) PC[FP]=a
        }
        else if (op=="JT") {
            v=pop()
            if (T[v]=="number") { if (v!=NAN && N[v]!=0) PC[FP]=a }
            else if (truth(v)) PC[FP]=a
        }
        else if (op=="JNULL") { v=pop(); if (v==U || v==NIL) PC[FP]=a }
        else if (op=="FUNC") push(closure(a,Env[FP]))
        else if (op=="CALL" || op=="NEW" || op=="CALLA" || op=="NEWA") {
            if (op=="CALLA" || op=="NEWA") {
                v=pop(); a=ALen[v]
                for (j=0;j<a;j++) push(get(v,str(j "")))
                op=op=="CALLA"?"CALL":"NEW"
            }
            i=SP-a
            self=(Ref[i]=="prop" || Ref[i]=="cached")?Base[i]:U
            if (Ref[i]=="super") self=class_super_self(Base[i])
            if (Ref[i]=="name" && WithObj[Base[i]]) self=WithObj[Base[i]]
            fn=read_slot(i)
            for (j=i+1;j<=SP;j++) if (Ref[j]!="") { S[j]=read_slot(j); Ref[j]="" }
            if (EX) continue
            if (b%2 && Native[fn]=="eval" && FnRealm[fn]==R) {
                v=direct_eval(arg(i,a,1)); SP=i-1; push(v); continue
            }
            tail=(op=="CALL" && frame_strict() && !Handlers[FP] && !Target[FP] && !AsyncResult[FP] && (b>=2 || Op[pc+1]=="RET"))
            v=start_call(fn,self,i,a,op=="NEW"?fn:0,i-1,tail)
            if (v) { SP=i-1; push(v) }
        } else if (op=="RET" || op=="END") {
            v=(op=="RET"?pop():(CurrentFn[FP]?U:Completion[FP]))
            if (EX) continue
            j=GenDelIter[FP]; i=RunningGen[FP]
            v=vm_return(v)
            if (j) { GenState[i]="done"; push(gen_result(v,1)); continue }
            if (FP==depth) return v
            push(v)
        } else if (op=="THROW") { v=pop(); if (!EX) EX=v }
        else if (op=="TRY") {
            h=++Handlers[FP]; CatchPC[FP,h]=a; FinallyPC[FP,h]=b
            CatchSP[FP,h]=SP; CatchEnv[FP,h]=Env[FP]
        } else if (op=="ENDTRY") Handlers[FP]--
        else if (op=="CATCH") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            v=pop(); Env[FP]=new_env(Env[FP]); bind(Env[FP],k,"catch",v)
        } else if (op=="NORMAL") push(completion("normal",U))
        else if (op=="USING") {
            e=Env[FP]
            if (!Resources[e]) Resources[e]=dispose_new()
            dispose_add(Resources[e],read_slot(SP),a)
        } else if (op=="DISPOSE") {
            e=Env[FP]; i=Resources[e]
            if (!i) continue
            if (Disposing[e]) {
                v=pop(); j=dispose_continue(i,DisposeRejected[e],v)
            } else {
                v=S[SP]; j=dispose_start(i,AbruptKind[v]=="throw",AbruptVal[v])
            }
            if (j) {
                Disposing[e]=1; PC[FP]--
                v=vm_suspend(dispose_awaiting(i))
                if (FP==depth) return v
                push(v)
            } else {
                delete Resources[e]; delete Disposing[e]; delete DisposeRejected[e]
                if (EX) { S[SP]=completion("throw",EX); EX=0 }
            }
        }
        else if (op=="FINALLY") {
            v=pop()
            if (AbruptKind[v]=="throw") EX=AbruptVal[v]
            else if (AbruptKind[v]=="return") {
                v=generator_return(AbruptVal[v])
                if (FP==depth) return v
                if (v) push(v)
            }
        }
        else if (op=="OBJECT") push(obj(I[R,"Object.prototype"],"Object"))
        else if (op=="ARRAY") push(array())
        else if (op=="FIELD") {
            v=pop(); k=tokey(pop())
            if (b) class_setname(v,k,"")
            define(S[SP],k,v,"wec")
        }
        else if (op=="APPEND") { v=pop(); append(S[SP],v) }
        else if (op=="HOLE") {
            k=str("length"); put(S[SP],k,binary("+",get(S[SP],k),num(1)),1)
        } else if (op=="SCOPE") Env[FP]=new_env(Env[FP])
        else if (op=="UNSCOPE") Env[FP]=Outer[Env[FP]]
        else if (op=="REGEXP") push(regex_literal(a,b))
        else if (op=="GENSTART") {
            v=obj(ordinary_proto(CurrentFn[FP],Async[Unit[FP]]?"AsyncGenerator.prototype":"Generator.prototype"),"Generator")
            GenState[v]="start"; save_activation(v); SP=ReturnSP[FP--]; R=Realm[FP]
            if (FP==depth) return v
            push(v)
        } else if (op=="AWAIT") {
            v=vm_suspend(pop())
            if (FP==depth) return v
            push(v)
        } else if (op=="YIELDSTAR") {
            v=pop(); i=RunningGen[FP]; j=S[SP]
            rr=generator_delegate_direct(i,j,v)
            if (rr<0) push(delegate_call(i,j,v))
            else if (rr==1) push(GenStepVal)
        } else if (op=="YIELDRES") {
            w=pop(); j=S[SP]; i=RunningGen[FP]
            if (GenMissingReturn[i]) {
                delete GenMissingReturn[i]; delete GenReceived[i]
                SP--; PC[FP]=A[a]
                v=generator_return(w)
                if (FP==depth) return v
                continue
            }
            if (IterSync[j]) { t=ItPendDone[j]; v=w }
            else {
                if (!isobj(w)) { fail("TypeError","invalid iterator result"); continue }
                t=truth(get(w,str("done")))
                if (EX) continue
                if (t || IterAsync[j]) v=get(w,str("value"))
                else { v=w; GenRaw[i]=1 }
                if (EX) continue
            }
            if (t) {
                SP--; PC[FP]=A[a]
                if (GenReceived[i]=="return") {
                    delete GenReceived[i]
                    v=generator_return(v)
                    if (FP==depth) return v
                    continue
                }
            }
            delete GenReceived[i]; push(v)
        } else if (op=="YIELD" || op=="DELEGATE") {
            v=pop()
            if (op=="DELEGATE") PC[FP]=a
            i=RunningGen[FP]; save_activation(i); GenState[i]="suspended"
            j=GenDelIter[FP]
            SP=ReturnSP[FP--]; R=Realm[FP]
            if (j) {
                if (GenRaw[i]) { delete GenRaw[i]; push(v) }
                else push(gen_result(v,0))
                continue
            }
            return v
        } else vm_extended(op,a,b,pc)
    }
    return U
}

function vm_extended(op,a,b,pc,    e,i,k,v,w) {
        if (op=="ARG" || op=="REST" || op=="ARGS") {
            e=Env[FP]
            if (op=="ARG") push(a<ActualN[e]?Actual[e,a+1]:U)
            else {
                v=array()
                for (i=(op=="REST"?a:0)+1;i<=ActualN[e];i++) append(v,Actual[e,i])
                push(v)
            }
        } else if (op=="BODYSCOPE") {
            Env[FP]=new_env(Env[FP]); instantiate(Unit[FP],Env[FP])
        } else if (op=="LET" || op=="CONST" || op=="VAR") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=Env[FP]
            if (op!="VAR" || !((e,k) in Binding)) bind(e,k,tolower(op),op=="VAR"?U:0)
        } else if (op=="RENEW") Env[FP]=renew(Env[FP])
        else if (op=="WITH") { v=box(pop()); Env[FP]=new_env(Env[FP]); WithObj[Env[FP]]=v }
        else if (op=="BADTARGET") fail("ReferenceError","invalid assignment target")
        else if (op=="FCOPY") {
            if (a in v_su) k=v_su[a]; else k=str(a)
            e=var_scope(Env[FP]); v=load_cell(Env[FP],k)
            if (!EX) {
                if (!((e,k) in Binding)) {
                    if (EnvGlobal[e]) {
                        if (own(EnvGlobal[e],k)) put(EnvGlobal[e],k,v,0)
                        else define(EnvGlobal[e],k,v,FKind[Unit[FP]]=="eval"?"wec":"we")
                        bind(e,k,"var",v)
                    } else {
                        bind(e,k,"var",v)
                        if (FKind[Unit[FP]]=="eval" && !Strict[Unit[FP]]) Deletable[e,k]=1
                    }
                } else if (Binding[e,k]!~/^(let|const)$/) store_cell(e,k,v,0,0)
            }
        } else if (op=="RTCHK") {
            v=read_slot(SP); if (v==U || v==NIL) fail("TypeError","cannot destructure null or undefined")
        } else if (op=="IMPORTMETA") push(import_meta(ScriptRoot[SrcId[Unit[FP]]]))
        else if (op=="IMPORT") {
            w=b?pop():U; v=pop(); push(dynamic_import(ScriptRoot[SrcId[Unit[FP]]],v,w,a))
        } else if (op=="ITERJD") { if (IterDone[S[SP]]) PC[FP]=a }
        else if (op=="ITERMISS") { if (ItMissing[S[SP-1]]) PC[FP]=a }
        else if (class_isop(op)) class_op(op,a,b)
        else if (op~/^(GETITER|ITERSTEP|ITERREST|ITERNEXT|ITERCLOSE|ITERFIN|ITERCALL|ITERRES|ITERCHK|FORIN|FORINNEXT|SPREAD|SPREADOBJ|OBJREST|TEMPLATE|PROTO)$/) iter_op(op,a,b)
        else unsupported("instruction " op " at " pc)
}
# Module records: loading, linking (live bindings, cycles, re-exports), namespaces,
# dynamic import and import.meta.  Parse-time tables are described in src/parse.awk.
#
# Exports for the VM:
#   js_link(u,realm)            load + link the graph of parsed module unit u; 0 + EX on error
#   run_dependencies(u,realm)   evaluate u's requests in order (deferred ones: only async deps)
#   import_meta(u)              import.meta object of module unit u (u = module root unit)
#   dynamic_import(u,spec,opts,phase)  -> promise id (u = referrer unit with UnitFile[u])
#   module_namespace(u)         namespace object; module_namespace_deferred(u) for `import defer`
#   module_touch(f)             deferred namespace getter hook: evaluates ModuleGetterDefer[f];
#                               returns 1, or 0 with EX set
#   module_evaluate_deferred(u) the same for any deferred namespace operation on module u
# Module getters (native "module.get") carry ModuleGetterEnv/ModuleGetterKey and
# ModuleGetterDefer.  Namespace objects have ModuleNS[ns]=module, ModuleNSDeferred[ns]=0|1,
# the sorted export names NSCount[ns]/NSName[ns,i] (raw UTF-8) and are non extensible.

# Module identity is the normalized path, in the referring realm and module type.
function module_path(ref,spec,    n,parts,out,i,j,abs,path) {
    if (substr(spec,1,1)!="/") { sub(/[^\/]*$/,"",ref); spec=ref spec }
    abs=substr(spec,1,1)=="/"
    n=split(spec,parts,"/")
    for (i=1;i<=n;i++) {
        if (parts[i]=="" || parts[i]==".") continue
        if (parts[i]==".." && j && out[j]!="..") { j--; continue }
        if (parts[i]==".." && abs) continue
        out[++j]=parts[i]
    }
    for (i=1;i<=j;i++) path=path (i>1 || abs ? "/" : "") out[i]
    if (path=="" && abs) path="/"
    return path
}
function module_load(ref,spec,type,realm,   path,k,u,s,v,i) {
    path=module_path(ref,spec); k=realm SUBSEP str(path) SUBSEP str(type)
    if (k in ModuleID) return ModuleID[k]
    if (k in ModuleFail) { EX=ModuleFail[k]; return 0 }
    if (type!="" && type!="json" && type!="text" && type!="bytes") {
        fail("SyntaxError","unsupported module type " type); ModuleFail[k]=EX; return 0
    }
    s=read_bytes(path)
    if (host_error!="") { fail("TypeError","cannot load " path ": " host_error); ModuleFail[k]=EX; return 0 }
    if (type=="") u=js_parse(s,"module",realm)
    else {
        if (type=="json") v=lib_parse(str(s))
        else if (type=="text") v=str(s)
        else {
            v=vm_construct(I[realm,"Uint8Array"],I[realm,"Uint8Array"],1,num(length(s)))
            for (i=1;i<=length(s) && !EX && !FAULT;i++) put(v,str(i-1 ""),num(ord[substr(s,i,1)]),1)
            if (!EX && !FAULT) BufIm[TaBuf[v]]=1
        }
        if (!EX && !FAULT) {
            u=js_parse("","module",realm)
            if (u) {
                Exports[u]=1; Exported[u,1]="default"; ELocal[u,1]="*default*"; ESpec[u,1]=""
                Reqs[u]=0; Imports[u]=0; ModuleValue[u]=v
            }
        }
    }
    if (EX && !FAULT) ModuleFail[k]=EX
    if (EX || FAULT || !u) return 0
    UnitFile[u]=path; ModuleID[k]=u
    return u
}

# ---- graph loading ------------------------------------------------------------

function module_dep(u,spec,type) { return ModReqDep[u,str(spec),str(type)] }
function module_graph(u,realm,   i,d,k) {
    if (ModuleEnv[u] || ModSeen[u]==ModGen) return 1
    ModSeen[u]=ModGen; ModList[++ModListN]=u
    k=realm SUBSEP str(module_path("",UnitFile[u])) SUBSEP str("")
    if (!ModuleValue[u] && !(k in ModuleID)) ModuleID[k]=u
    for (i=1;i<=Reqs[u];i++) {
        d=module_load(UnitFile[u],ReqSpec[u,i],ReqType[u,i],realm)
        if (!d) return 0
        if (ReqPhase[u,i]=="source") {
            fail("SyntaxError","source phase import of " ReqSpec[u,i] " is not available"); return 0
        }
        ModReqDep[u,str(ReqSpec[u,i]),str(ReqType[u,i])]=d
        if (!module_graph(d,realm)) return 0
    }
    return 1
}

# ---- export resolution -------------------------------------------------------
# module_resolve(m,name): 0 not found, 1 found (ModRM/ModRB), 2 ambiguous.
# ModRB is the raw binding name in module ModRM, or "*namespace*".

function module_resolve(m,name,   i,st) {
    for (i=1;i<=ModRSN;i++) if (ModRSM[i]==m && ModRSName[i]==name) return 0
    ModRSM[++ModRSN]=m; ModRSName[ModRSN]=name
    st=module_resolve1(m,name)
    ModRSN--
    return st
}
function module_resolve1(m,name,   i,j,dep,st,found,fm,fb,lb) {
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i] || Exported[m,i]!=name) continue
        if (ESpec[m,i]!="") {
            dep=module_dep(m,ESpec[m,i],EType[m,i])
            if (ENs[m,i]) { ModRM=dep; ModRB="*namespace*"; return 1 }
            return module_resolve(dep,EImported[m,i])
        }
        lb=ELocal[m,i]
        for (j=1;j<=Imports[m];j++) {
            if (Imported[m,j]=="" || Local[m,j]!=lb) continue
            dep=module_dep(m,Spec[m,j],ImportType[m,j])
            if (ImportStar[m,j]) {
                ModRM=dep
                ModRB=ImportPhase[m,j]=="defer" ? "*deferrednamespace*" : "*namespace*"
                return 1
            }
            return module_resolve(dep,Imported[m,j])
        }
        ModRM=m; ModRB=lb
        return 1
    }
    if (name=="default") return 0
    for (i=1;i<=Exports[m];i++) {
        if (!EStar[m,i]) continue
        dep=module_dep(m,ESpec[m,i],EType[m,i])
        st=module_resolve(dep,name)
        if (st==2) return 2
        if (st==1) {
            if (found && (fm!=ModRM || fb!=ModRB)) return 2
            found=1; fm=ModRM; fb=ModRB
        }
    }
    if (found) { ModRM=fm; ModRB=fb }
    return found
}
function module_names(m,star,   i,dep,k) {
    if (ModStar[m]==ModStarGen) return
    ModStar[m]=ModStarGen
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i]) continue
        if (star && Exported[m,i]=="default") continue
        k=str(Exported[m,i])
        if (ModNameMark[k]==ModStarGen) continue
        ModNameMark[k]=ModStarGen; ModNameList[++ModNameN]=Exported[m,i]
    }
    for (i=1;i<=Exports[m];i++)
        if (EStar[m,i]) module_names(module_dep(m,ESpec[m,i],EType[m,i]),1)
}

# ---- linking -----------------------------------------------------------------

function js_link(u,realm,   i,m,n,e,ok) {
    if (ModuleEnv[u]) return u
    ModListN=0; ModGen++; ModRSN=0
    ok=module_graph(u,realm)
    n=ModListN
    for (i=1;i<=n;i++) ModLinking[i]=ModList[i]
    if (ok) {
        for (i=1;i<=n;i++) {
            m=ModLinking[i]
            e=ModuleEnv[m]=new_env(RootEnv[realm]); ModuleState[m]=1; ModuleStatus[m]=1
            instantiate(m,e)
            if (ModuleValue[m]) bind(e,str("*default*"),"const",ModuleValue[m])
        }
        for (i=1;i<=n && ok;i++) ok=module_link_one(ModLinking[i])
    }
    if (!ok) {
        for (i=1;i<=n;i++) { ModuleEnv[ModLinking[i]]=0; ModuleState[ModLinking[i]]=0 }
        return 0
    }
    return u
}
function module_link_one(m,   i,e,dep,k,name,st) {
    e=ModuleEnv[m]; ModRSN=0
    for (i=1;i<=Exports[m];i++) {
        if (EStar[m,i]) continue
        if (module_resolve(m,Exported[m,i])!=1) {
            fail("SyntaxError","unresolvable export " Exported[m,i]); return 0
        }
    }
    for (i=1;i<=Imports[m];i++) {
        name=Imported[m,i]
        if (name=="") continue
        dep=module_dep(m,Spec[m,i],ImportType[m,i]); k=str(Local[m,i])
        if (ImportStar[m,i]) {
            bind(e,k,"const",ImportPhase[m,i]=="defer" ? module_namespace_deferred(dep) : module_namespace(dep))
            continue
        }
        ModRSN=0; st=module_resolve(dep,name)
        if (st==0) { fail("SyntaxError","missing export " name " in " Spec[m,i]); return 0 }
        if (st==2) { fail("SyntaxError","ambiguous export " name " in " Spec[m,i]); return 0 }
        if (ModRB=="*namespace*") bind(e,k,"const",module_namespace(ModRM))
        else if (ModRB=="*deferrednamespace*") bind(e,k,"const",module_namespace_deferred(ModRM))
        else { bind(e,k,"import",0); AliasEnv[e,k]=ModuleEnv[ModRM]; AliasName[e,k]=str(ModRB) }
    }
    return 1
}

# ---- namespaces --------------------------------------------------------------

function module_namespace(u) { return module_ns(u,0) }
function module_namespace_deferred(u) { return module_ns(u,1) }
function module_ns(u,deferred,   ns,i,j,n,k,f,t,names,nm,key,x) {
    if (deferred ? DeferNS[u] : Namespace[u]) return deferred ? DeferNS[u] : Namespace[u]
    ns=obj(NIL,"Module")
    if (deferred) DeferNS[u]=ns; else Namespace[u]=ns
    ModuleNS[ns]=u; ModuleNSDeferred[ns]=deferred
    bind(ModuleEnv[u],str(deferred ? "*deferred*" : "*namespace*"),"const",ns)
    ModStarGen++; ModNameN=0; module_names(u,0)
    n=0
    for (i=1;i<=ModNameN;i++) {
        ModRSN=0
        if (module_resolve(u,ModNameList[i])!=1) continue
        names[++n]=ModNameList[i]; NSB[ns,n]=ModRM; NSR[ns,n]=ModRB
    }
    # sort by UTF-16 code unit order (fixed width lowercase hex)
    for (i=2;i<=n;i++) {
        t=names[i]; x=NSB[ns,i]; key=NSR[ns,i]
        for (j=i-1;j>=1 && str_hex(str(names[j]))>str_hex(str(t));j--) {
            names[j+1]=names[j]; NSB[ns,j+1]=NSB[ns,j]; NSR[ns,j+1]=NSR[ns,j]
        }
        names[j+1]=t; NSB[ns,j+1]=x; NSR[ns,j+1]=key
    }
    NSCount[ns]=n
    for (i=1;i<=n;i++) {
        NSName[ns,i]=names[i]
        k=str(names[i]); f=native("module.get","get " names[i],0)
        if (NSR[ns,i]=="*namespace*") {
            module_ns(NSB[ns,i],0)
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str("*namespace*")
        } else if (NSR[ns,i]=="*deferrednamespace*") {
            module_namespace_deferred(NSB[ns,i])
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str("*deferred*")
        } else {
            ModuleGetterEnv[f]=ModuleEnv[NSB[ns,i]]; ModuleGetterKey[f]=str(NSR[ns,i])
        }
        if (deferred) ModuleGetterDefer[f]=u
        # Install the live cell internally, bypassing the namespace's rejection
        # of new properties through [[DefineOwnProperty]].
        ob_ordef(ns,k,0,U,1,f,1,U,"","1","0")
    }
    define(ns,W["toStringTag"],str(deferred ? "Deferred Module" : "Module"),""); FrozenExt[ns]=1
    return ns
}
function module_watch(u, p,   f) {
    if (ModuleWatched[u]) return
    ModuleWatched[u]=1
    f=native("module.done","",1)
    ModuleDoneOf[f]=u
    promise_react(p,f,f,0)
}
function module_scc_evaluated(m,   r) {
    r=ModCycleRoot[m]
    if (r) return ModuleStatus[r]==4
    return ModuleStatus[m]==4
}
function module_ready_sync(m,   i,d) {
    if (ModReadySeen[m]==ModReadyGen) return 1
    ModReadySeen[m]=ModReadyGen
    if (module_scc_evaluated(m)) return 1
    if (ModuleStatus[m]==2 || ModuleStatus[m]==3) return 0
    if (HasTLA[m]) return 0
    for (i=1;i<=Reqs[m];i++) {
        d=module_dep(m,ReqSpec[m,i],ReqType[m,i])
        if (!module_ready_sync(d)) return 0
    }
    return 1
}
function module_touch(f) { return ModuleGetterDefer[f] ? module_evaluate_deferred(ModuleGetterDefer[f]) : 1 }
function module_touch_ns(ns,   u, p) {
    if (!ModuleNSDeferred[ns]) return 1
    u=ModuleNS[ns]
    if (!u) return 1
    if (module_scc_evaluated(u)) {
        if (u in ModuleErr) { EX=ModuleErr[u]; return 0 }
        ModuleNSDeferred[ns]=0; return 1
    }
    ModReadyGen++
    if (!module_ready_sync(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    module_run(u,R)
    if (EX || FAULT) return 0
    p=ModuleEvalP[u]
    if (p && PromiseState[p]=="rejected") { EX=PromiseResult[p]; return 0 }
    if (!module_scc_evaluated(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    ModuleNSDeferred[ns]=0
    return 1
}
function module_touch_key(ns, k) {
    if (T[k]=="string" && k!=str("then")) return module_touch_ns(ns)
    return 1
}

# ---- evaluation --------------------------------------------------------------

function module_run(m,realm,   v,root) {
    if (m in ModuleErr) { EX=ModuleErr[m]; return U }
    if (ModuleState[m]>=2) {
        root=ModCycleRoot[m] ? ModCycleRoot[m] : m
        if (root!=m && (root in ModuleErr)) { EX=ModuleErr[root]; return U }
        if (root!=m && ModuleEvalP[root] && PromiseState[ModuleEvalP[root]]=="rejected") {
            EX=PromiseResult[ModuleEvalP[root]]; return U
        }
        if (ModuleEvalP[m] && PromiseState[ModuleEvalP[m]]=="rejected") {
            EX=PromiseResult[ModuleEvalP[m]]; return U
        }
        return ModuleEvalP[m] ? ModuleEvalP[m] : U
    }
    v=js_run(m,realm)
    if (EX) { ModuleErr[m]=EX; ModuleStatus[m]=4 }
    return v
}
function module_gather(m,   i) {
    if (ModAMark[m]==ModAGen) return
    if (ModuleStatus[m]==2 || module_scc_evaluated(m)) return
    ModAMark[m]=ModAGen
    if (HasTLA[m]) { ModAL[++ModALN]=m; return }
    for (i=1;i<=Reqs[m];i++) module_gather(ModReqDep[m,str(ReqSpec[m,i]),str(ReqType[m,i])])
}
function module_run_async(m,realm,   base,i,top,ad,v) {
    ModAGen++; base=top=ModALN; ModDepsN=0
    module_gather(m)
    top=ModALN
    for (i=base+1;i<=top && !EX && !FAULT;i++) {
        ad=ModAL[i]
        v=module_run(ad,realm)
        if (EX || FAULT) break
        if (isobj(v) && Kind[v]=="Promise") ModDeps[++ModDepsN]=v
        else if (ModuleEvalP[ad] && Kind[ModuleEvalP[ad]]=="Promise") ModDeps[++ModDepsN]=ModuleEvalP[ad]
    }
    ModALN=base
}
function module_defer_start(p,ns,   id,i,ok,no) {
    id=++ModDeferN
    ModDeferP[id]=p; ModDeferNS[id]=ns; ModDeferRem[id]=ModDepsN; ModDeferDone[id]=0
    for (i=1;i<=ModDepsN;i++) {
        ok=native("module.defer.ok","",1); no=native("module.defer.no","",1)
        ModDeferOf[ok]=id; ModDeferOf[no]=id
        promise_then(ModDeps[i],ok,no)
    }
}
function module_defer_react(f,x,ok,   id) {
    id=ModDeferOf[f]
    if (ModDeferDone[id]) return U
    if (!ok) {
        ModDeferDone[id]=1
        promise_settle(ModDeferP[id],1,x)
        return U
    }
    if (--ModDeferRem[id] == 0) {
        ModDeferDone[id]=1
        promise_resolve_into(ModDeferP[id],ModDeferNS[id])
    }
    return U
}
# Do not await back-edges into the current DFS. Visit every sibling before
# suspending a parent on the outstanding async evaluation promises.
function module_wait(u,d,p,   v,yes,no) {
    if (!ModOnStack[d] && ModCycleRoot[d]) d=ModCycleRoot[d]
    v=ModuleEvalP[d]
    if (!v || PromiseState[v]=="fulfilled") return p
    if (!p) p=ModuleEvalP[u]=promise_new()
    yes=native("module.ready","",1); no=native("module.failed","",1)
    ModuleParent[yes]=ModuleParent[no]=u
    ModuleWaiting[u]++
    promise_then(v,yes,no)
    return p
}
function run_dependencies(u,realm,   i,d,v,p,abase,atop,ad,j,x) {
    ModDfn[u]=ModLow[u]=++ModDfnNext
    ModOnStack[u]=1; ModStack[++ModStackN]=u
    for (i=1;i<=Reqs[u] && !EX && !FAULT;i++) {
        d=module_dep(u,ReqSpec[u,i],ReqType[u,i])
        if (ReqPhase[u,i]=="defer") {
            ModAGen++; abase=ModALN
            module_gather(d)
            atop=ModALN
            for (j=abase+1;j<=atop && !EX && !FAULT;j++) {
                ad=ModAL[j]
                v=module_run(ad,realm)
                if (EX || FAULT) break
                if (!ModuleVisiting[ad]) p=module_wait(u,ad,p)
            }
            ModALN=abase
            continue
        }
        v=module_run(d,realm)
        if (ModOnStack[d] && ModLow[d]<ModLow[u]) ModLow[u]=ModLow[d]
        if (EX || FAULT || ModuleVisiting[d]) continue
        # Once a component has left the DFS stack, its completion is that
        # of its cycle root, even when this edge names another member.
        p=module_wait(u,d,p)
    }
    if (ModLow[u]==ModDfn[u] || EX || FAULT) {
        do {
            x=ModStack[ModStackN--]; delete ModOnStack[x]
            ModCycleRoot[x]=u
        } while (x!=u && ModStackN)
    }
    return p
}
function module_resume(f,failed,v,   u,p) {
    u=ModuleParent[f]; p=ModuleEvalP[u]
    if (PromiseState[p]!="pending") return U
    if (failed) { ModuleErr[u]=v; ModuleStatus[u]=4; promise_settle(p,1,v); return U }
    if (--ModuleWaiting[u]) return U
    ModuleStatus[u]=2
    v=js_body(u,ModuleEnv[u])
    if (EX) {
        ModuleStatus[u]=4
        v=ModuleErr[u]=EX; EX=0; promise_settle(p,1,v); return U
    }
    if (isobj(v) && Kind[v]=="Promise") ModuleStatus[u]=3
    else ModuleStatus[u]=4
    promise_resolve_into(p,v)
    return U
}
function module_evaluate_deferred(u,   v) {
    if (module_scc_evaluated(u)) {
        if (u in ModuleErr) { EX=ModuleErr[u]; return 0 }
        return 1
    }
    ModReadyGen++
    if (!module_ready_sync(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    v=module_run(u,R)
    if (EX) return 0
    if (!module_scc_evaluated(u)) { fail("TypeError","cannot synchronously evaluate deferred module"); return 0 }
    return 1
}

# ---- import.meta and import() -------------------------------------------------

function import_meta(u) {
    if (!ModMeta[u]) ModMeta[u]=obj(NIL,"Object")
    return ModMeta[u]
}
function module_reject(p,   e) {
    e=EX; EX=0
    promise_settle(p,1,e)
    return p
}
function dynamic_import(u,specId,optionsId,phaseRaw,   p,spec,type,wi,ks,n,i,k,v,f) {
    p=promise_new()
    spec=tostr(specId)
    if (EX) return module_reject(p)
    if (optionsId && optionsId!=U) {
        if (!isobj(optionsId)) { fail("TypeError","import options must be an object"); return module_reject(p) }
        wi=get(optionsId,str("with"))
        if (EX) return module_reject(p)
        if (wi!=U) {
            if (!isobj(wi)) { fail("TypeError","import attributes must be an object"); return module_reject(p) }
            ks=keys(wi,1,0)
            if (EX) return module_reject(p)
            n=N[get(ks,str("length"))]
            for (i=0;i<n;i++) {
                k=get(ks,str(i ""))
                v=get(wi,k)
                if (EX) return module_reject(p)
                if (T[v]!="string") { fail("TypeError","import attribute values must be strings"); return module_reject(p) }
                if (text(k)!="type") { fail("TypeError","unsupported import attribute " text(k)); return module_reject(p) }
                type=text(v)
            }
        }
    }
    f=native("module.import","",2)
    ImportRef[f]=u; ImportKind[f]=type; ImportStage[f]=phaseRaw
    job_enqueue_call(f,U,2,p,spec)
    return p
}
function module_import(f,p,spec,    u,type,phaseRaw,realm,m,r,ns) {
    u=ImportRef[f]; type=ImportKind[f]; phaseRaw=ImportStage[f]; realm=R
    delete ImportRef[f]; delete ImportKind[f]; delete ImportStage[f]
    if (phaseRaw=="source") { fail("SyntaxError","source phase import is not available"); return module_reject(p) }
    m=module_load(UnitFile[u],text(spec),type,realm)
    if (!m || !js_link(m,realm)) {
        if (FAULT) return p
        return module_reject(p)
    }
    if (phaseRaw=="defer") {
        module_run_async(m,realm)
        if (EX) return module_reject(p)
        ns=module_namespace_deferred(m)
        if (ModDepsN) {
            module_defer_start(p,ns)
            return p
        }
        r=0
    } else {
        r=module_run(m,realm)
        if (EX) return module_reject(p)
        ns=module_namespace(m)
        if (!(isobj(r) && Kind[r]=="Promise")) r=0
    }
    if (r) {
        f=native("module.get","",1)
        ModuleGetterEnv[f]=ModuleEnv[m]; ModuleGetterKey[f]=str(phaseRaw=="defer" ? "*deferred*" : "*namespace*")
        promise_resolve_into(p,promise_then(r,f,0))
    } else promise_resolve_into(p,ns)
    return p
}
function callable(f) { return T[f]=="function" }
function isctor(f) {
    if (!callable(f)) return 0
    if (Kind[f]=="Proxy") return proxy_isctor(f)
    if (BoundFn[f]) return isctor(BoundFn[f])
    if (Code[f]) return !Arrow[Code[f]] && !Generator[Code[f]] && !Async[Code[f]] && FKind[Code[f]]!~/^(method|get|set|field|static)$/
    return Native[f]=="Proxy" || own(f,str("prototype"))
}
function ordinary_proto(nt,name,   p) {
    if (nt) {
        if (!PrototypeKey) PrototypeKey=str("prototype")
        if (Kind[nt]!="Proxy" && ((nt,PrototypeKey) in Attr) && !index(Attr[nt,PrototypeKey],"a"))
            p=Prop[nt,PrototypeKey]
        else p=get(nt,PrototypeKey)
        if (isobj(p)) return p
    }
    p=nt?shr_fnrealm(nt):R
    if (EX || FAULT) return U
    return I[p,name]
}
function func_obj(name,arity,   f) {
    f=obj(I[R,"Function.prototype"],"Function"); T[f]="function"; FnRealm[f]=R
    define(f,str("length"),num(arity),"c"); define(f,str("name"),str(name),"c")
    return f
}
function native(dispatch,name,arity,   f) {
    f=func_obj(name,arity); Native[f]=dispatch; return f
}
function method(owner,name,dispatch,arity,    f) {
    f=native(dispatch,name,arity); define(owner,str(name),f,"wc"); return f
}
function global(name,id) { define(Global[R],str(name),id,"wc"); return id }
function ctor(name,arity,    f,p) {
    I[R,name]=f=global(name,native(name,name,arity))
    if (name=="Symbol") define(f,str("length"),num(0),"c")
    p=I[R,name ".prototype"]
    if (!p) I[R,name ".prototype"]=p=obj(I[R,"Object.prototype"],"Object")
    define(f,str("prototype"),p,""); define(p,str("constructor"),f,"wc")
    return f
}
function symbol_new(desc,    s) { s=alloc("symbol"); Desc[s]=desc; return s }
function js_realm(parent,   old,r,p,f,i,n,names,k,o,x) {
    old=R; r=R=++RealmCount
    p=I[R,"Object.prototype"]=obj(NIL,"Object")
    Global[R]=obj(p,"global"); RootEnv[R]=new_env(0); EnvGlobal[RootEnv[R]]=Global[R]
    VarScope[RootEnv[R]]=1
    I[R,"Function.prototype"]=f=obj(p,"Function"); T[f]="function"; Native[f]="Function.prototype"; FnRealm[f]=R
    define(f,str("length"),num(0),"c"); define(f,str("name"),str(""),"c")
    ctor("Object",1); ctor("Function",1)
    global("globalThis",Global[R]); global("print",native("print","print",1)); global("eval",native("eval","eval",1))
    define(Global[R],str("undefined"),U,""); define(Global[R],str("NaN"),NAN,""); define(Global[R],str("Infinity"),PINF,"")
    method(f,"call","Function.call",1); method(f,"apply","Function.apply",2)
    method(f,"bind","Function.bind",1); method(f,"toString","Function.toString",0)
    n=split("Array Boolean String Number BigInt Symbol Promise Error EvalError RangeError ReferenceError SyntaxError TypeError URIError AggregateError",names," ")
    for (i=1;i<=n;i++) {
        k=names[i]; ctor(k,k=="AggregateError"?2:1); o=I[R,k ".prototype"]
        if (k~/Error$/) {
            if (k!="Error") { Proto[o]=I[R,"Error.prototype"]; Proto[I[R,k]]=I[R,"Error"] }
            define(o,str("name"),str(k),"wc"); define(o,str("message"),str(""),"wc")
        }
        if (k=="String" || k=="Boolean" || k=="Number" || k=="Symbol" || k=="BigInt") {
            method(o,"valueOf",k ".valueOf",0); method(o,"toString",k ".toString",0)
        }
    }
    Kind[I[R,"Array.prototype"]]="Array"; ALen[I[R,"Array.prototype"]]=0
    Kind[I[R,"Number.prototype"]]="Number"; Kind[I[R,"Boolean.prototype"]]="Boolean"
    Kind[I[R,"String.prototype"]]="String"
    Box[I[R,"Number.prototype"]]=num(0); Box[I[R,"Boolean.prototype"]]=FALSE
    Box[I[R,"String.prototype"]]=str(""); define(I[R,"String.prototype"],str("length"),num(0),"")
    method(I[R,"Error.prototype"],"toString","Error.toString",0)
    method(I[R,"Error"],"isError","Error.isError",1)
    accessor(I[R,"Error.prototype"],str("stack"),native("Error.getStack","get stack",0),native("Error.setStack","set stack",1),"c")
    method(I[R,"Symbol"],"for","Symbol.for",1); method(I[R,"Symbol"],"keyFor","Symbol.keyFor",1)
    n=split("asyncIterator hasInstance isConcatSpreadable iterator match matchAll replace search species split toPrimitive toStringTag unscopables dispose asyncDispose",names," ")
    for (i=1;i<=n;i++) {
        k=names[i]; if (!W[k]) W[k]=symbol_new(str("Symbol." k))
        I[R,"Symbol." k]=W[k]; define(I[R,"Symbol"],str(k),W[k],"")
    }
    define(I[R,"Symbol.prototype"],W["toStringTag"],str("Symbol"),"c")
    define(f,W["hasInstance"],native("hasInstance","[Symbol.hasInstance]",1),"")
    x=I[R,"ThrowTypeError"]=native("ThrowTypeError","",0)
    define(x,str("length"),num(0),""); define(x,str("name"),str(""),""); FrozenExt[x]=1
    accessor(f,str("arguments"),x,x,"c"); accessor(f,str("caller"),x,x,"c")
    define(I[R,"Symbol.prototype"],W["toPrimitive"],native("Symbol.valueOf","[Symbol.toPrimitive]",1),"c")
    accessor(I[R,"Symbol.prototype"],str("description"),native("Symbol.description","get description",0),U,"c")
    o=HostObject[R]=global("$262",obj(p,"Object")); define(o,str("global"),Global[R],"wec")
    method(o,"evalScript","$262.evalScript",1); method(o,"createRealm","$262.createRealm",0)
    method(o,"detachArrayBuffer","$262.detachArrayBuffer",1); method(o,"gc","$262.gc",0)
    x=native("AbstractModuleSource","AbstractModuleSource",0); define(o,str("AbstractModuleSource"),x,"wec")
    p=obj(p,"Object"); define(x,str("prototype"),p,""); define(p,str("constructor"),x,"wc")
    accessor(p,W["toStringTag"],native("AbstractModuleSource.tag","get [Symbol.toStringTag]",0),U,"c")
    object_init(); big_init(); col_init(); seq_init(); lib_init(); promise_init(); regex_init(); buffer_init(); date_init(); gc_init()
    extra_init()
    p=I[R,"Generator.prototype"]=obj(I[R,"Iterator.prototype"],"Object")
    define(p,W["toStringTag"],str("Generator"),"c")
    method(p,"next","Generator.next",1); method(p,"throw","Generator.throw",1); method(p,"return","Generator.return",1)
    function_family("GeneratorFunction","generator",p)
    function_family("AsyncFunction","async",0)
    o=I[R,"AsyncIterator.prototype"]=obj(I[R,"Object.prototype"],"Object")
    extra_async_iterator(o)
    define(o,W["asyncIterator"],native("identity","[Symbol.asyncIterator]",0),"wc")
    p=I[R,"AsyncGenerator.prototype"]=obj(o,"Object")
    define(p,W["toStringTag"],str("AsyncGenerator"),"c")
    method(p,"next","AsyncGenerator.next",1); method(p,"throw","AsyncGenerator.throw",1)
    method(p,"return","AsyncGenerator.return",1)
    function_family("AsyncGeneratorFunction","asyncgenerator",p)
    R=old; return r
}
function function_family(name,kind,iterator,   f,p) {
    f=I[R,name]=native("DynamicFunction",name,1); DynamicKind[f]=kind
    Proto[f]=I[R,"Function"]
    p=I[R,name ".prototype"]=obj(I[R,"Function.prototype"],"Object")
    define(f,str("prototype"),p,""); define(p,str("constructor"),f,"c")
    define(p,W["toStringTag"],str(name),"c")
    if (iterator) {
        define(p,str("prototype"),iterator,"c")
        define(iterator,str("constructor"),p,"c")
    }
}
# Capture source locations at construction, without consulting observable
# name/message properties on the receiver or its prototype chain.
function error_stack(   i,u,path,frames) {
    for (i=FP;i>0 && i>FP-10;i--) {
        u=Unit[i]; path=UnitFile[ScriptRoot[SrcId[u]]]
        frames=frames (frames!=""?"\n":"") "    at " Fname[u] " (" (path!=""?path:CurrentFile) ":" Line[PC[i]-1] ")"
    }
    return frames!=""?frames:CurrentFile ":" ERRLINE
}
function error_set_stack(o,v,   k) {
    if (!isobj(o) || o==I[R,"Error.prototype"] || T[v]!="string") return fail("TypeError","invalid stack assignment")
    k=str("stack")
    if (own(o,k)) put(o,k,v,1)
    else if (!EX && !define(o,k,v,"wec")) return fail("TypeError","cannot define stack")
    return U
}
function js_error(name,msg,   o) {
    o=obj(I[R,name ".prototype"],"Error")
    if (msg!=U) define(o,str("message"),msg,"wc")
    return o
}
function fail(name,msg) {
    if (!EX && !FAULT) EX=js_error(name,str(msg))
    return U
}
function box(v,   k,o) {
    if (isobj(v)) return v
    if (v==NIL || v==U) return fail("TypeError","cannot convert null or undefined to object")
    k=T[v]; k=(k=="bigint"?"BigInt":toupper(substr(k,1,1)) substr(k,2))
    o=obj(I[R,k ".prototype"],k); Box[o]=v
    if (k=="String") define(o,str("length"),num(str_len(v)),"")
    return o
}
function primitive(v,hint,   fn,x,i) {
    if (!isobj(v)) return v
    fn=get(v,W["toPrimitive"])
    if (EX || FAULT) return U
    if (fn!=U && fn!=NIL) {
        if (!callable(fn)) return fail("TypeError","@@toPrimitive is not callable")
        x=invoke(fn,v,1,str(hint)); if (EX || FAULT || !isobj(x)) return x
        return fail("TypeError","invalid primitive result")
    }
    for (i=0;i<2;i++) {
        fn=get(v,str((hint=="string")!=i?"toString":"valueOf"))
        if (EX || FAULT) return U
        if (callable(fn)) { x=invoke(fn,v,0); if (EX || FAULT || !isobj(x)) return x }
    }
    return fail("TypeError","cannot convert object to primitive")
}
function symbol_string(v) { return str("Symbol(" (Desc[v]==U?"":text(Desc[v])) ")") }
function direct_eval(s,indirect,   context,u,e,depth,caller,fn) {
    if (T[s]!="string") return s
    caller=Unit[FP]; context="eval"
    if (!indirect) {
        fn=class_fn_at(FP)
        if (Strict[caller] || (caller==FP && StrictNow[caller])) context=context " strict"
        if (fn) context=context " fn"
        if ((fn in HomeObject) && HomeObject[fn]) context=context " method"
        if (ClsDerived[fn]) context=context " ctor"
        if (FKind[Code[fn]]~/^(static|field)$/) context=context " field"
        if (class_haspriv(Env[FP])) context=context " priv"
    }
    u=js_parse(text(s),context,R)
    if (EX || FAULT) return U
    ScriptRoot[SrcId[u]]=ScriptRoot[SrcId[caller]]
    depth=FP; e=new_env(indirect?RootEnv[R]:Env[FP]); instantiate(u,e)
    if (EX || FAULT) return U
    frame(u,e,indirect?Global[R]:Receiver[FP],0,SP)
    if (!indirect) class_evalframe(depth)
    return vm_loop(depth)
}
function eval_script(s,   u) {
    if (T[s]!="string") return s
    u=js_parse(text(s),"script",R)
    if (EX || FAULT) return U
    return js_run(u,R)
}
function DynamicKindName(k) {
    if (k=="generator") return "Generator"
    if (k=="async") return "Async"
    if (k=="asyncgenerator") return "AsyncGenerator"
    return ""
}
function native_name(f,   k,v) {
    if (Kind[f]=="Proxy" || BoundFn[f]) return ""
    k=str("name"); if (!own(f,k)) return ""
    v=get(f,k)
    if (EX || FAULT) return ""
    if (T[v]!="string") return ""
    v=text(v)
    if (v ~ /^((get|set) )?([A-Za-z_$][A-Za-z0-9_$]*|\[Symbol\.[A-Za-z]+\])$/) return v
    return ""
}
function function_op(name,self,argc,base,nt,   x,y,i,n,v,b,f,body,params,p,l) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="Function.prototype") return U
    if (name=="Function" || name=="DynamicFunction") {
        if (name=="Function") DynamicKind[ActiveFn]=""
        for (i=1;i<argc;i++) params=params (i>1?",":"") text(tostr(S[base+i]))
        body=argc?text(tostr(S[base+argc])):""
        f=js_parse_function(DynamicKind[ActiveFn],params,body,R)
        if (EX || FAULT) return U
        f=closure(f,RootEnv[R])
        if (nt) {
            p=ordinary_proto(nt,(DynamicKind[ActiveFn]==""?"":DynamicKindName(DynamicKind[ActiveFn])) "Function.prototype")
            if (EX || FAULT) return U
            Proto[f]=p
        }
        return f
    }
    if (!callable(self)) return fail("TypeError","not callable")
    if (name=="Function.call") return vm_apply(self,x,base+1,argc?argc-1:0,0)
    if (name=="Function.apply") {
        if (y==U || y==NIL) return invoke(self,x,0)
        if (!isobj(y)) return fail("TypeError","arguments must be an object")
        if (Native[self]=="String.fromCodePoint" && Kind[y]=="Array") {
            v=seq_apply_fromcodepoint(y)
            if (v!=0) return v
        }
        n=int(N[tonum(get(y,str("length")))]); b=SP
        for (i=0;i<n && !EX;i++) push(get(y,str(i "")))
        v=vm_apply(self,x,b,SP-b,0); SP=b; return v
    }
    if (name=="Function.bind") {
        p=ob_gpo(self); if (EX || FAULT) return U
        l=0
        if (own(self,str("length"))) {
            v=get(self,str("length")); if (EX || FAULT) return U
            if (T[v]=="number") {
                if (v==PINF) l=PINF; else if (v==NINF || v==NAN) l=0
                else { l=N[v]; l=(l<0?-int(-l):int(l))-(argc?argc-1:0); l=l>0?l:0 }
                if (v!=PINF) l=num(l)
            }
        }
        if (!l) l=num(0)
        v=get(self,str("name")); if (EX || FAULT) return U
        f=func_obj("bound " (T[v]=="string"?text(v):""),0)
        define(f,str("length"),l,"c")
        Proto[f]=p
        Kind[f]="Bound"; BoundFn[f]=self; BoundThis[f]=x; BoundCount[f]=argc?argc-1:0
        for (i=2;i<=argc;i++) BoundArg[f,i-1]=S[base+i]
        return f
    }
    if (Code[self]) return str(js_source(Code[self]))
    v=native_name(self)
    return str("function " v "() { [native code] }")
}
function error_new(name,nt,argc,base,   agg,m,opts,errs,o,p,it,v,e) {
    agg=(name=="AggregateError")
    if (agg) { errs=arg(base,argc,1); m=arg(base,argc,2); opts=arg(base,argc,3) }
    else { m=arg(base,argc,1); opts=arg(base,argc,2) }
    p=ordinary_proto(nt,name ".prototype")
    if (EX || FAULT) return U
    o=obj(p,"Error")
    if (m!=U) { m=tostr(m); if (EX || FAULT) return U; define(o,str("message"),m,"wc") }
    if (isobj(opts) && has(opts,str("cause"))) {
        if (EX || FAULT) return U
        v=get(opts,str("cause")); if (EX || FAULT) return U
        define(o,str("cause"),v,"wc")
    }
    if (EX || FAULT) return U
    if (agg) {
        e=array()
        it=iter_open(errs); if (EX || FAULT) return U
        while (1) {
            v=iter_step(it); if (EX || FAULT) return U
            if (IterDone[it]) break
            append(e,v)
        }
        define(o,str("errors"),e,"wc")
    }
    return o
}
function builtin(name,self,argc,base,nt,   x,y,v,o,i,k,p,q,j,u) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="String.fromCharCode") return seq_s_fromcharcode(argc,base)
    if (name=="Global.decodeURIComponent" || name=="Global.decodeURI" || name=="Global.encodeURI" || name=="Global.encodeURIComponent")
        return lib_call(name,self,argc,base,nt)
    if (name=="Date" || substr(name,1,5)=="Date." || substr(name,1,9)=="Temporal.") return date_call(name,self,argc,base,nt)
    if (name=="auto.get") return class_priv_get(self,AutoSlot[ActiveFn])
    if (name=="auto.set") { class_priv_put(self,AutoSlot[ActiveFn],x); return U }
    if (name=="print") { v=tostr(x); if (!EX) output(v); return U }
    if (name=="eval") return direct_eval(x,1)
    if (name=="$262.evalScript") return eval_script(x)
    if (name=="$262.createRealm") return HostObject[js_realm(R)]
    if (name=="$262.detachArrayBuffer") return buffer_detach(x)
    if (name=="$262.gc") return fail("Error","forced collection unavailable")
    if (name=="AbstractModuleSource") return fail("TypeError","abstract constructor")
    if (name=="AbstractModuleSource.tag") return U
    if (name=="Error.getStack") {
        if (!isobj(self)) return fail("TypeError","invalid stack receiver")
        return Kind[self]=="Error"?str(ErrorStack[self]):U
    }
    if (name=="Error.setStack") return error_set_stack(self,x)
    if (name=="Function.caller") {
        for (i=FP;i>1;i--) if (CurrentFn[i]==self) {
            v=class_fn_at(i-1)
            if (!v || T[v]!="function" || !Code[v]) return NIL
            return (Strict[Code[v]] || Generator[Code[v]] || Async[Code[v]] || FnRealm[v]!=R)?NIL:v
        }
        return NIL
    }
    if (name=="Function.arguments") {
        for (i=FP;i>=1;i--) if (CurrentFn[i]==self) {
            if (FrameArgsObj[i]) return FrameArgsObj[i]
            v=obj(I[R,"Object.prototype"],"Arguments")
            for (j=1;j<=CallArgc[i];j++) define(v,str(j-1 ""),CallArg[i,j],"wec")
            define(v,str("length"),num(CallArgc[i]),"wc")
            if (Code[self] && !Strict[Code[self]]) define(v,str("callee"),self,"wc")
            FrameArgsObj[i]=v
            return v
        }
        return NIL
    }
    if (name=="ThrowTypeError") return fail("TypeError","restricted function property")
    if (name=="identity") return self
    if (name=="hasInstance") return bool(ordinary_hasinstance(self,x))
    if (name=="DynamicFunction" || name~/^Function(\.|$)/) return function_op(name,self,argc,base,nt)
    if (name~/^(Error|RangeError|ReferenceError|TypeError|SyntaxError|URIError|EvalError|AggregateError)$/) return error_new(name,nt,argc,base)
    if (name=="Error.isError") return bool(isobj(x) && Kind[x]=="Error")
    if (name=="Error.toString") {
        if (!isobj(self)) return fail("TypeError","invalid receiver")
        x=get(self,str("name")); if (EX || FAULT) return U
        p=x==U?"Error":text(tostr(x)); if (EX || FAULT) return U
        y=get(self,str("message")); if (EX || FAULT) return U
        q=y==U?"":text(tostr(y)); if (EX || FAULT) return U
        return str(p==""?q:(q==""?p:p ": " q))
    }
    if (name=="Symbol") {
        if (nt) return fail("TypeError","Symbol is not a constructor")
        return symbol_new(x==U?U:tostr(x))
    }
    if (name=="Symbol.for") {
        k=tostr(x); if (!Registry[k]) { v=Registry[k]=symbol_new(k); Registered[v]=k }
        return Registry[k]
    }
    if (name=="Symbol.keyFor") {
        if (T[x]!="symbol") return fail("TypeError","symbol required")
        return Registered[x]?Registered[x]:U
    }
    if (name=="String" || name=="Number" || name=="Boolean") {
        if (name=="String") v=!argc?str(""):(!nt && T[x]=="symbol"?symbol_string(x):tostr(x))
        if (name=="Number") v=!argc?num(0):(T[x]=="bigint"?big_tonumber(x):tonum(x))
        if (name=="Boolean") v=bool(truth(x))
        if (!nt) return v
        o=box(v); Proto[o]=ordinary_proto(nt,name ".prototype"); return o
    }
    if (name~/^(String|Number|BigInt|Boolean|Symbol)\.valueOf$/ || name~/^(String|Boolean|Symbol)\.toString$/ || name=="Symbol.description") {
        v=Box[self]?Box[self]:self; k=substr(name,1,index(name,".")-1)
        if (T[v]!=tolower(k)) return fail("TypeError","incompatible " k " receiver")
        if (name=="Symbol.description") return Desc[v]
        if (name~/valueOf$/) return v
        return T[v]=="symbol"?symbol_string(v):tostr(v)
    }
    if (name~/^Generator\./) return generator_step(self,substr(name,11),x)
    if (name~/^AsyncGenerator\./) return async_gen_request(self,substr(name,16),x)
    if (name=="gen.returned" || name=="gen.failed") return async_gen_returned(ActiveFn,name=="gen.failed",x)
    if (name=="module.import") return module_import(ActiveFn,x,y)
    if (name=="module.defer.ok") return module_defer_react(ActiveFn,x,1)
    if (name=="module.defer.no") return module_defer_react(ActiveFn,x,0)
    if (name=="module.ready" || name=="module.failed") return module_resume(ActiveFn,name=="module.failed",x)
    if (name=="module.done") {
        u=ModuleDoneOf[ActiveFn]
        if (u && ModuleStatus[u]==3) ModuleStatus[u]=4
        return U
    }
    if (name=="module.get") {
        if (ModuleGetterKey[ActiveFn]!=str("then") && !module_touch(ActiveFn)) return U
        return load_cell(ModuleGetterEnv[ActiveFn],ModuleGetterKey[ActiveFn])
    }
    if (name=="resume" || name=="rejectResume") return vm_resume(ActiveFn,x,name=="rejectResume")
    if (name=="asyncsync.ok" || name=="asyncsync.fail") return async_sync_react(ActiveFn,x,name=="asyncsync.fail")
    if ((v=object_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=big_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=seq_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=lib_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=col_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=promise_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=regex_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=buffer_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=date_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=gc_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    if ((v=extra_call(name,self,argc,base,nt))) return v
    if (EX || FAULT) return U
    return unsupported("native " name)
}
# statement.awk -- statement compiler.  Entry points:
#   cp_statements(list)  compile the K children of `list` (fn top, block, case body)
#   cp_stmt(n)           compile one statement node
#
# Control stack (CpCn entries, CpCk kind): break/continue/return unwind it, emitting
# the cleanup of every construct they leave (UNSCOPE, ENDTRY, iterator close, inlined
# finally, `using` disposal).  There is no break/continue completion record: a jump
# out of a try-finally inlines the finally block (the FINALLY op only resumes normal,
# throw and return records).
#   kinds: scope (UNSCOPE) | try (ENDTRY) | slot (CpCa stack values to DROP)
#          iter (for-of TRY + iterator close, CpCa=async) | fin (try-finally region,
#          CpFn=finally block) | using (disposal wrapper) | loop | switch | label
# Extra ops used beyond parse.awk: USING a=sync|async, DISPOSE, ITERJD a=pc (rec at TOS
# done => jump), ITERMISS a=pc ([rec,res]: missing `return` method => jump).

function cp_cvon() { return FKind[CpU]=="script" || FKind[CpU]=="eval" }
function cp_cvundef() { if (cp_cvon()) { emit("PUSH",U); emit("SETCV") } }
function cp_to(pc,t) { A[pc]=t }

function cp_push(kind,operand,labels,bd,   i) {
    i=++CpCn; CpCk[i]=kind; CpCa[i]=operand; CpLb[i]=labels; CpBd[i]=bd
    CpBkN[i]=0; CpCtN[i]=0; CpHid[i]=0
    return i
}
function cp_hasusing(list,   i,s) {
    for (i=1;i<=PS_N[list];i++) {
        s=PS_K[list,i]
        if (PS_T[s]=="var" && (PS_A[s]=="using" || PS_A[s]=="awaitusing")) return 1
    }
    return 0
}
function cp_usopen(   i) {
    i=cp_push("using",0,"",0); CpUx[i]=emit("TRY",0,0)
}
function cp_usclose(   i,x) {
    i=CpCn; x=CpUx[i]; CpCn--
    emit("ENDTRY"); emit("NORMAL"); B[x]=CpEnd+1; emit("DISPOSE"); emit("FINALLY")
}

# Close iterator rec at TOS (hasval: rec sits below a pending return value).
function cp_iterclose(async,hasval,   x,y) {
    if (hasval) emit("SWAP")
    if (!async) { emit("ITERCLOSE"); return }
    x=emit("ITERJD"); emit("ITERCALL",0,"return"); y=emit("ITERMISS")
    emit("AWAIT"); emit("ITERCHK"); cp_to(y,CpEnd+1); emit("DROP")
    cp_to(x,CpEnd+1); emit("DROP")
}
function cp_inlinefin(i,hasval,   f,cv,j,top,slots) {
    f=CpFn[i]; cv=cp_cvon(); top=CpCn
    emit("ENDTRY")
    if (cv) { emit("GETCV"); cp_cvundef() }
    for (j=i;j<=top;j++) CpHid[j]++
    slots=(hasval?1:0)+(cv?1:0)
    if (slots) cp_push("slot",slots)
    cp_stmt(f)
    if (slots) CpCn--
    for (j=i;j<=top;j++) CpHid[j]--
    if (cv) emit("SETCV")
}
function cp_unwind(down,hasval,   i,k,j,top) {
    top=CpCn
    for (i=top;i>down;i--) {
        if (CpHid[i]) continue
        k=CpCk[i]
        if (k=="scope") emit("UNSCOPE")
        else if (k=="try") emit("ENDTRY")
        else if (k=="slot") { for (j=0;j<CpCa[i];j++) { if (hasval) emit("SWAP"); emit("DROP") } }
        else if (k=="iter") { emit("ENDTRY"); cp_iterclose(CpCa[i],hasval) }
        else if (k=="fin") cp_inlinefin(i,hasval)
        else if (k=="using") { emit("ENDTRY"); emit("NORMAL"); emit("DISPOSE"); emit("FINALLY") }
    }
}
function cp_find(label,wantloop,   i) {
    for (i=CpCn;i>0;i--) {
        if (CpHid[i]) continue
        if (label=="") {
            if (CpCk[i]=="loop" || (!wantloop && CpCk[i]=="switch")) return i
        } else if (index(CpLb[i],"|" label "|") && (!wantloop || CpCk[i]=="loop")) return i
    }
    return 0
}
function cp_endbreaks(i,   k) {
    for (k=1;k<=CpBkN[i];k++) cp_to(CpBk[i,k],CpEnd+1)
}
function cp_endconts(i,t,   k) {
    for (k=1;k<=CpCtN[i];k++) cp_to(CpCt[i,k],t)
}

function cp_statements(list,   i,u) {
    u=cp_hasusing(list)
    if (u) cp_usopen()
    for (i=1;i<=PS_N[list] && !FAULT;i++) cp_stmt(PS_K[list,i])
    if (u) cp_usclose()
}
function cp_block(n,   d,sc) {
    d=PS_DL[n]; sc=(d && DL_c[d])
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    cp_statements(n)
    if (sc) { CpCn--; emit("UNSCOPE") }
}
function cp_stmt(n) { cp_st(n,"") }

function cp_bnames(p,   t,i,q) {
    t=PS_T[p]
    if (t=="id") emit("LET",PS_A[p])
    else if (t=="default") cp_bnames(PS_A[p])
    else if (t=="rest") cp_bnames(PS_A[p])
    else if (t=="arrpat") { for (i=1;i<=PS_N[p];i++) if (PS_T[PS_K[p,i]]!="hole") cp_bnames(PS_K[p,i]) }
    else if (t=="objpat") {
        for (i=1;i<=PS_N[p];i++) { q=PS_K[p,i]; cp_bnames(PS_T[q]=="rest"?PS_A[q]:PS_B[q]) }
    }
}
function cp_var(n,   kind,i,d,pat,init) {
    kind=PS_A[n]
    for (i=1;i<=PS_N[n];i++) {
        d=PS_K[n,i]; pat=PS_A[d]; init=PS_B[d]; CpLine=PS_L[d]
        if (kind=="var") {
            if (!init) continue
            if (PS_T[pat]=="id") {
                emit("NAME",PS_A[pat]); cp_named(init,PS_A[pat]); emit("SET"); emit("DROP")
            } else { cp_expr(init); cp_pattern(pat,0) }
        } else {
            if (init) { if (PS_T[pat]=="id") cp_named(init,PS_A[pat]); else cp_expr(init) }
            else emit("PUSH",U)
            if (kind=="using" || kind=="awaitusing") emit("USING",kind=="using"?"sync":"async")
            cp_pattern(pat,1)
        }
    }
}

function cp_st(n,lab,   t,a,b,c,d,i,x,y,hv,cv) {
    if (FAULT) return
    t=PS_T[n]; a=PS_A[n]; b=PS_B[n]; c=PS_C[n]; d=PS_D[n]; CpLine=PS_L[n]
    if (t!="while" && t!="do" && t!="for" && t!="forin" && t!="forof" && t!="switch" && t!="labeled" && lab!="") {
        i=cp_push("label",0,lab,CpCn)
        cp_st(n,"")
        CpCn--
        cp_endbreaks(i)
        return
    }
    if (t=="expr") {
        if (!cp_cvon() && (cp_assign_stmt(a) || cp_discard(a))) return
        cp_expr(a); if (cp_cvon()) emit("SETCV"); else emit("DROP")
    }
    else if (t=="var") cp_var(n)
    else if (t=="empty" || t=="debugger") { }
    else if (t=="block") cp_block(n)
    else if (t=="if") {
        cp_cvundef(); x=cp_jcond(a,0); cp_stmt(b)
        if (c) { y=emit("JMP"); patch(x); cp_stmt(c); patch(y) } else patch(x)
    } else if (t=="while") {
        cp_cvundef(); i=cp_push("loop",0,lab,CpCn); x=CpEnd+1
        y=cp_jcond(a,0); cp_stmt(b); emit("JMP",x); patch(y)
        cp_endconts(i,x); CpCn--; cp_endbreaks(i)
    } else if (t=="do") {
        cp_cvundef(); i=cp_push("loop",0,lab,CpCn); x=CpEnd+1
        cp_stmt(a); y=CpEnd+1; z=cp_jcond(b,1); cp_to(z,x)
        cp_endconts(i,y); CpCn--; cp_endbreaks(i)
    } else if (t=="for") cp_for(n,lab)
    else if (t=="forin" || t=="forof") cp_forin(n,lab)
    else if (t=="return") {
        if (a) cp_expr(a,0,Strict[CpU] && !Async[CpU] && !Generator[CpU]); else emit("PUSH",U)
        if (a && Async[CpU] && Generator[CpU]) emit("AWAIT")
        cp_unwind(0,1); emit("RET")
    } else if (t=="break") {
        i=cp_find(a,0); cp_unwind(CpBd[i],0); CpBk[i,++CpBkN[i]]=emit("JMP")
    } else if (t=="continue") {
        i=cp_find(a,1); cp_unwind(i,0); CpCt[i,++CpCtN[i]]=emit("JMP")
    } else if (t=="throw") { cp_expr(a); emit("THROW") }
    else if (t=="with") {
        cp_cvundef(); cp_expr(a); emit("WITH"); cp_push("scope"); cp_stmt(b); CpCn--; emit("UNSCOPE")
    } else if (t=="labeled") cp_st(b,lab "|" a "|")
    else if (t=="try") cp_try(n)
    else if (t=="switch") cp_switch(n,lab)
    else if (t=="fn") {
        if (FN_hoist[n]) emit("FCOPY",FN_bind[n]!=""?FN_bind[n]:FN_name[n])
    } else if (t=="class") {
        cp_class(n); emit("INIT",CL_bind[n]!=""?CL_bind[n]:PS_A[n])
    } else if (t=="exportdefault") {
        if (PS_T[a]=="fn" && FN_decl[a]) { }
        else if (PS_T[a]=="class" && CL_decl[a]) { cp_class(a); emit("INIT",CL_bind[a]) }
        else { cp_expr(a); emit("INIT","*default*") }
    } else unsupported("statement " t)
}

function cp_for(n,lab,   d,sc,bd,i,init,us,rn,top,jf,cont,t) {
    bd=CpCn; cp_cvundef(); d=PS_DL[n]; sc=(d && DL_c[d]); init=PS_A[n]
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    us=(init && PS_T[init]=="var" && (PS_A[init]=="using" || PS_A[init]=="awaitusing"))
    if (us) cp_usopen()
    if (init) { if (PS_T[init]=="var") cp_stmt(init); else { cp_expr(init); emit("DROP") } }
    rn=(sc && PS_clo[n] && !us)
    if (rn) emit("RENEW")
    i=cp_push("loop",0,lab,bd); top=CpEnd+1
    if (PS_B[n]) jf=cp_jcond(PS_B[n],0)
    cp_stmt(PS_D[n]); cont=CpEnd+1
    if (rn) emit("RENEW")
    if (PS_C[n]) { if (!cp_discard(PS_C[n])) { cp_expr(PS_C[n]); emit("DROP") } }
    emit("JMP",top)
    if (PS_B[n]) patch(jf)
    cp_endconts(i,cont); CpCn--
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    cp_endbreaks(i)
}

function cp_forin(n,lab,   t,isof,as,bd,d,sc,left,dcl,pat,knd,i,fx,lp,je,us,x,y,z,sk) {
    t=PS_T[n]; isof=(t=="forof"); as=(isof && PS_D[n]); bd=CpCn; cp_cvundef()
    d=PS_DL[n]; sc=(d && DL_c[d]); left=PS_A[n]; us=0
    if (PS_T[left]=="var") {
        dcl=PS_K[left,1]; pat=PS_A[dcl]; knd=PS_A[left]; us=(knd=="using" || knd=="awaitusing")
        if (PS_B[dcl]) { cp_expr(PS_B[dcl]); cp_pattern(pat,0) }
    }
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_expr(PS_B[n]); emit("UNSCOPE") }
    else cp_expr(PS_B[n])
    if (isof) { emit("GETITER",as?1:0); fx=emit("TRY",0,0); cp_push("iter",as?1:0) }
    else { emit("FORIN"); cp_push("slot",1) }
    i=cp_push("loop",0,lab,bd); lp=CpEnd+1
    if (isof) {
        if (as) { emit("ITERCALL",0,""); emit("AWAIT"); je=emit("ITERRES") }
        else je=emit("ITERNEXT")
    } else je=emit("FORINNEXT")
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    if (PS_T[left]=="var") {
        if (us) emit("USING",knd=="using"?"sync":"async")
        cp_pattern(pat,knd!="var")
    } else cp_pattern(left,0)
    if (us) cp_usopen()
    cp_stmt(PS_C[n])
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    emit("JMP",lp)
    cp_endconts(i,lp); CpCn--
    cp_to(je,CpEnd+1)
    if (isof) {
        emit("ENDTRY"); emit("DROP"); sk=emit("JMP"); B[fx]=CpEnd+1
        if (!as) { emit("ITERFIN"); emit("FINALLY") }
        else {
            emit("SWAP"); x=emit("ITERJD"); y=emit("TRY",0,0)
            emit("ITERCALL",0,"return"); z=emit("ITERMISS"); emit("AWAIT"); cp_to(z,CpEnd+1)
            emit("ENDTRY"); emit("DROP"); z=emit("JMP"); cp_to(y,CpEnd+1); emit("DROP")
            cp_to(x,CpEnd+1); cp_to(z,CpEnd+1); emit("DROP"); emit("FINALLY")
        }
        patch(sk)
    } else emit("DROP")
    CpCn=bd; cp_endbreaks(i)
}

function cp_switch(n,lab,   bd,i,d,sc,us,k,c,j,s,dj,nt,dflt,tests,x) {
    bd=CpCn; cp_cvundef(); cp_expr(PS_A[n])
    i=cp_push("switch",0,lab,bd); cp_push("slot",1)
    d=PS_DL[n]; sc=(d && DL_c[d])
    if (sc) { emit("SCOPE"); cp_scopedecls(d); cp_push("scope") }
    us=0
    for (k=1;k<=PS_N[n] && !us;k++) us=cp_hasusing(PS_K[n,k])
    if (us) cp_usopen()
    nt=0; dflt=0
    for (k=1;k<=PS_N[n];k++) {
        c=PS_K[n,k]
        if (PS_A[c]) {
            emit("DUP"); cp_expr(PS_A[c]); emit("BINARY","==="); tests[k]=emit("JT")
        } else dflt=k
    }
    dj=emit("JMP")
    for (k=1;k<=PS_N[n];k++) {
        c=PS_K[n,k]
        if (PS_A[c]) cp_to(tests[k],CpEnd+1); else cp_to(dj,CpEnd+1)
        for (j=1;j<=PS_N[c] && !FAULT;j++) cp_stmt(PS_K[c,j])
    }
    if (!dflt) cp_to(dj,CpEnd+1)
    if (us) cp_usclose()
    if (sc) { CpCn--; emit("UNSCOPE") }
    emit("DROP")
    CpCn=bd; cp_endbreaks(i)
}

function cp_try(n,   blk,pat,cblk,fin,fx,tx,j,cv,ti,d) {
    blk=PS_A[n]; pat=PS_B[n]; cblk=PS_C[n]; fin=PS_D[n]; cv=cp_cvon()
    cp_cvundef()
    if (fin) { fx=emit("TRY",0,0); ti=cp_push("fin",0); CpFn[ti]=fin }
    if (cblk) { tx=emit("TRY",0,0); cp_push("try") }
    cp_block(blk)
    if (cblk) {
        CpCn--; emit("ENDTRY"); j=emit("JMP"); cp_to(tx,CpEnd+1)
        cp_cvundef()
        d=PS_DL[n]
        if (pat && PS_T[pat]=="id") { emit("CATCH",PS_A[pat]); cp_push("scope") }
        else if (pat) { emit("SCOPE"); cp_bnames(pat); cp_pattern(pat,1); cp_push("scope") }
        else { emit("DROP"); emit("SCOPE"); cp_push("scope") }
        if (pat) { emit("SCOPE"); cp_push("scope") }
        if (d) cp_scopedecls(d)
        cp_statements(cblk)
        if (pat) { CpCn--; emit("UNSCOPE") }
        CpCn--; emit("UNSCOPE"); patch(j)
    }
    if (fin) {
        CpCn--; emit("ENDTRY"); emit("NORMAL"); B[fx]=CpEnd+1
        if (cv) { emit("GETCV"); cp_cvundef() }
        cp_push("slot",1+(cv?1:0))
        cp_stmt(fin)
        CpCn--
        if (cv) emit("SETCV")
        emit("FINALLY")
    }
}
# class.awk -- classes, private names, super, object-literal methods.
#
# Instructions handled by class_op(op,a,b) (see parse.awk header):
#   CLASS PRIVDECL PRIVKEY PRIVIN METHOD PRIVMETH FIELDDEF STATICINIT SUPERCALL
#   SUPERCALLA SUPERPROP OMETH.   Test class_isop(op) in the dispatcher.
#
# State (all prefixed Cls/Priv/Sup so they never collide):
#   ClsDef[f]=1 class constructor, ClsDerived[f], HomeObject[f] (home object of any method)
#   ClsIN[f] ClsIK[f,i] ClsII[f,i]        instance fields (key, initializer closure or U)
#   ClsPN[f] ClsPL[f,i] ClsPF[f,pn,kind]  instance private methods/accessors (kind m g s)
#   ClsSN[f] ClsSK[f,i] ClsSI[f,i] ClsSB[f,i]  static elements (key, closure, block flag)
#   Private names are fresh "symbol" ids (PrivName[pn]=1, Desc[pn]="#x"), never visible
#   to property enumeration.  Private elements live apart from properties:
#   PrivK[o,pn] "f" field | "m" method | "a" accessor, PrivV (value / method), PrivG/PrivS.
#   Name "#x" is bound in the class scope as the environment binding "#x".
#   super.x references are Ref[i]=="super" with Base[i]=holder id (SupThis/SupBase[holder]).
#   Derived constructors keep `this` and new.target uncommitted in env bindings
#   "%this" (Cell 0 until super() returns) and "%nt".
#
# Hooks the VM must call (see class_* below):
#   THIS            push(Receiver[FP]?Receiver[FP]:class_this())
#   NEW_TARGET      push(class_newtarget())
#   read_slot       Ref[i]=="super" -> class_super_get(Base[i],S[i]);
#                   Ref[i]=="prop" && PrivName[S[i]] -> class_priv_get(Base[i],S[i])
#   write_slot      same pair with class_super_put(Base[i],S[i],v,strict) / class_priv_put(Base[i],S[i],v)
#   CALL/NEW self   Ref[i]=="super" ? class_super_self(Base[i]) : (prop ? Base[i] : U)
#   DELETE          Ref[SP]=="super" -> class_super_delete()
#   closure() arrow class_capture(f)  after ArrowThis[f]=Receiver[FP]
#   start_call      after the not-a-constructor check: if (class_nocall(fn,nt)) return U
#                   self for `nt`: FKind[u]=="derived" ? 0 : obj(...)
#                   after frame(): if (ClsDef[fn]) class_enter(fn,e,self,nt)
#                   (do not bind the class's own Fname in a class ctor env; the parser's
#                    inner class binding provides it)
#   vm_return       else if (Target[FP]) v=class_ctor_result(v)
#   direct eval     after frame() of the eval unit: class_evalframe(callerFP)

function class_isop(op) {
    return op ~ /^(CLASS|PRIVDECL|PRIVKEY|PRIVIN|METHOD|PRIVMETH|FIELDDEF|AUTODEF|STATICINIT|SUPERCTOR|SUPERCALL|SUPERCALLA|SUPERBIND|SUPERPROP|OMETH)$/
}

function class_op(op,a,b,    f,p,k,fn,o,u,st,kind) {
    if (op=="CLASS") class_create(a,b+0)
    else if (op=="PRIVDECL") class_privdecl(a)
    else if (op=="PRIVKEY") push(class_privname(a))
    else if (op=="PRIVIN") {
        o=pop(); k=class_privname(a)
        if (EX) return
        if (!isobj(o)) { fail("TypeError","Cannot use 'in' operator to search for '" text(Desc[k]) "' in a non-object"); return }
        push(bool((o,k) in PrivK))
    } else if (op=="METHOD") {
        fn=pop(); k=pop()
        class_defmethod(b+0?S[SP-1]:S[SP],k,fn,a,"0")
    } else if (op=="OMETH") {
        fn=pop(); k=pop()
        class_defmethod(S[SP],k,fn,a,"1")
    } else if (op=="PRIVMETH") {
        fn=pop(); st=0; kind=b
        if (length(kind)==2) { st=1; kind=substr(kind,2,1) }
        class_privmeth(S[SP-1],S[SP],a,kind,st,fn)
    } else if (op=="AUTODEF") {
        fn=pop(); k=pop()
        class_auto_define(S[SP-1],S[SP],b+0,k,fn)
    } else if (op=="FIELDDEF") {
        fn=pop(); k=pop()
        class_fielddef(S[SP-1],S[SP],a,b+0,k,fn)
    } else if (op=="STATICINIT") {
        p=pop(); class_staticinit(S[SP])
    } else if (op=="SUPERCTOR") class_superctor()
    else if (op=="SUPERCALL") class_super_invoke(a+0,0)
    else if (op=="SUPERCALLA") class_super_invoke(0,1)
    else if (op=="SUPERBIND") class_superbind()
    else if (op=="SUPERPROP") class_superprop()
}

# ------------------------------------------------------------ frames and this

function class_fn_at(fr,   f) {
    f=CurrentFn[fr]?CurrentFn[fr]:EvalFn[fr]
    if (f && Code[f] && Arrow[Code[f]]) f=ArrowOuter[f]
    return f
}
function class_nt_at(fr,   u) {
    if (Target[fr]) return Target[fr]
    u=Unit[fr]
    if (Arrow[u] && CurrentFn[fr]) return ArrowTarget[CurrentFn[fr]]?ArrowTarget[CurrentFn[fr]]:U
    if (EvalNT[fr]) return EvalNT[fr]
    return U
}
function class_newtarget() { return class_nt_at(FP) }
function class_capture(f) {
    ArrowOuter[f]=class_fn_at(FP); ArrowTarget[f]=class_nt_at(FP)
}
function class_evalframe(cf) {
    EvalFn[FP]=class_fn_at(cf); EvalNT[FP]=class_nt_at(cf)
}
function class_this(   e,k) {
    if (Receiver[FP]) return Receiver[FP]
    k=str("%this"); e=resolve(Env[FP],k)
    if (e && Cell[e,k]) return Cell[e,k]
    return fail("ReferenceError","Must call super constructor in derived class before accessing 'this' or returning from derived constructor")
}
function class_bindthis(v,   e,k) {
    k=str("%this"); e=resolve(Env[FP],k)
    if (!e) return fail("SyntaxError","'super' keyword unexpected here")
    if (Cell[e,k]) return fail("ReferenceError","Super constructor may only be called once")
    Cell[e,k]=v
    if (!Receiver[FP]) Receiver[FP]=v
    return v
}
# 1 (with a pending TypeError) when a class constructor is called without new
function class_nocall(fn,nt) {
    if (nt || !ClsDef[fn]) return 0
    fail("TypeError","Class constructor cannot be invoked without 'new'")
    return 1
}
function class_enter(fn,e,self,nt) {
    bind(e,str("%nt"),"const",nt?nt:U)
    if (ClsDerived[fn]) bind(e,str("%this"),"let",0)
    else class_fields(fn,self)
}
function class_ctor_result(v,   fn) {
    if (isobj(v)) return v
    fn=CurrentFn[FP]
    if (!ClsDerived[fn]) return Receiver[FP]
    if (v!=U) return fail("TypeError","Derived constructors may only return object or undefined")
    return class_this()
}

# ------------------------------------------------------------ class definition

function class_create(u,derived,   sup,pp,cp,f,proto) {
    pp=I[R,"Object.prototype"]; cp=I[R,"Function.prototype"]
    if (derived) {
        sup=pop()
        if (EX) return
        if (sup==NIL) pp=NIL
        else {
            if (!isctor(sup)) return class_bad("Class extends value is not a constructor or null")
            pp=get(sup,str("prototype"))
            if (EX) return
            if (pp!=NIL && !isobj(pp)) return class_bad("Class extends value does not have valid prototype property")
            cp=sup
        }
    }
    proto=obj(pp,"Object")
    f=func_obj(Fname[u],(u in Length)?Length[u]:Params[u])
    Proto[f]=cp; Code[f]=u; Captured[f]=Env[FP]
    ClsDef[f]=1; ClsDerived[f]=derived; HomeObject[f]=proto
    ClsIN[f]=0; ClsPN[f]=0; ClsSN[f]=0
    define(f,str("prototype"),proto,"")
    define(proto,str("constructor"),f,"wc")
    push(f); push(proto)
}
function class_bad(msg) { fail("TypeError",msg) }

function class_privname(a,   k,e) {
    k=str(substr(a,1,1)=="#"?a:"#" a)
    e=resolve(Env[FP],k)
    if (!e) return fail("SyntaxError","Private field '" a "' must be declared in an enclosing class")
    return Cell[e,k]
}
function class_haspriv(e) {
    while (e) { if (HasPriv[e]) return 1; e=Outer[e] }
    return 0
}
function class_privdecl(a,   n,k,f,pn) {
    n=substr(a,1,1)=="#"?a:"#" a
    k=str(n); f=S[SP-1]
    if (SP>1 && ClsDef[f] && (f,n) in ClsPD) pn=ClsPD[f,n]
    else {
        pn=alloc("symbol"); Desc[pn]=k; PrivName[pn]=1
        if (SP>1 && ClsDef[f]) ClsPD[f,n]=pn
    }
    bind(Env[FP],k,"const",pn)
    HasPriv[Env[FP]]=1
}

# ------------------------------------------------------------ methods

function class_setname(fn,key,prefix,   n) {
    if (T[key]=="symbol") n=PrivName[key]?text(Desc[key]):(Desc[key]==U?"":"[" text(Desc[key]) "]")
    else n=text(key)
    define(fn,str("name"),str(prefix n),"c")
}
# Define method/getter/setter fn at target.  kind m|g|s, en "1" for enumerable.
function class_defmethod(target,key,fn,kind,en,   ok,pre) {
    if (EX) return 0
    pre=(kind=="g"?"get ":(kind=="s"?"set ":""))
    class_setname(fn,key,pre); HomeObject[fn]=target
    if (kind=="g") ok=ob_defown(target,key,0,U,1,fn,0,U,"",en,"1")
    else if (kind=="s") ok=ob_defown(target,key,0,U,0,U,1,fn,"",en,"1")
    else ok=ob_defown(target,key,1,fn,0,U,0,U,"1",en,"1")
    if (!EX && !ok) fail("TypeError","Cannot redefine property: " ob_kn(key))
    return ok
}
function class_privmeth(f,proto,a,kind,st,fn,   pn,k,pre,o) {
    if (EX) return
    pn=class_privname(a)
    if (EX) return
    pre=(kind=="g"?"get ":(kind=="s"?"set ":""))
    class_setname(fn,pn,pre)
    o=st?f:proto; HomeObject[fn]=o
    if (st) { class_pmadd(f,pn,kind,fn); return }
    if (!((f,pn) in ClsPQ)) { ClsPQ[f,pn]=1; ClsPL[f,++ClsPN[f]]=pn }
    ClsPF[f,pn,kind]=fn
}
# add a private method/accessor half to object o, merging getter+setter pairs
function class_pmadd(o,pn,kind,fn) {
    if ((o,pn) in PrivK) {
        if (PrivK[o,pn]=="a" && kind!="m" && ((kind=="g" && PrivG[o,pn]==U) || (kind=="s" && PrivS[o,pn]==U))) {
            if (kind=="g") PrivG[o,pn]=fn
            else PrivS[o,pn]=fn
            return
        }
    return fail("TypeError","Cannot initialize " text(Desc[pn]) " twice on the same object")
  }
  if (!ob_isext(o)) {
    if (EX) return
    return fail("TypeError","Cannot add private element to nonextensible object")
  }
  if (kind=="m") { PrivK[o,pn]="m"; PrivV[o,pn]=fn }
    else {
        PrivK[o,pn]="a"; PrivG[o,pn]=(kind=="g"?fn:U); PrivS[o,pn]=(kind=="s"?fn:U)
    }
}
function class_auto_define(f,proto,st,key,fn,   bp,gf,sf,target,i) {
    if (EX) return
    bp=alloc("symbol"); Desc[bp]=str("#accessor"); PrivName[bp]=1
    gf=native("auto.get","get",0); AutoSlot[gf]=bp
    sf=native("auto.set","set",1); AutoSlot[sf]=bp
    class_setname(gf,key,"get ")
    class_setname(sf,key,"set ")
    target=st?f:proto
    if (!ob_defown(target,key,0,U,1,gf,1,sf,"","","1") && !EX)
        fail("TypeError","Cannot define auto-accessor " ob_kn(key))
    if (EX) return
    if (st) {
        i=++ClsSN[f]; ClsSK[f,i]=bp; ClsSI[f,i]=fn; ClsSB[f,i]=0
    } else {
        i=++ClsIN[f]; ClsIK[f,i]=bp; ClsII[f,i]=fn
    }
}
function class_fielddef(f,proto,a,st,key,fn,   i) {
    if (EX) return
    if (a=="block") key=U
    else if (fn!=U) HomeObject[fn]=st?f:proto
    if (fn!=U && a=="block") HomeObject[fn]=f
    if (st) {
        i=++ClsSN[f]; ClsSK[f,i]=key; ClsSI[f,i]=fn; ClsSB[f,i]=(a=="block")
    } else {
        i=++ClsIN[f]; ClsIK[f,i]=key; ClsII[f,i]=fn
    }
}

# ------------------------------------------------------------ private elements

function class_priv_missing(pn,   m) {
    return fail("TypeError","Cannot access private member " text(Desc[pn]) " from an object whose class did not declare it")
}
function class_priv_get(o,pn,   g) {
    if (!isobj(o)) {
        if (o==U || o==NIL) return fail("TypeError","Cannot read properties of " T[o] " (reading '" text(Desc[pn]) "')")
        return class_priv_missing(pn)
    }
    if (!((o,pn) in PrivK)) return class_priv_missing(pn)
    if (PrivK[o,pn]!="a") return PrivV[o,pn]
    g=PrivG[o,pn]
    if (g==U) return fail("TypeError","'" text(Desc[pn]) "' was defined without a getter")
    return invoke(g,o,0)
}
function class_priv_put(o,pn,v,   s) {
    if (!isobj(o)) {
        if (o==U || o==NIL) return fail("TypeError","Cannot set properties of " T[o] " (setting '" text(Desc[pn]) "')")
        return class_priv_missing(pn)
    }
    if (!((o,pn) in PrivK)) return class_priv_missing(pn)
    if (PrivK[o,pn]=="f") { PrivV[o,pn]=v; return v }
    if (PrivK[o,pn]=="m") return fail("TypeError","Private method '" text(Desc[pn]) "' is not writable")
    s=PrivS[o,pn]
    if (s==U) return fail("TypeError","'" text(Desc[pn]) "' was defined without a setter")
    invoke(s,o,1,v)
    return v
}
function class_priv_fieldadd(o,pn,v) {
  if ((o,pn) in PrivK) return fail("TypeError","Cannot initialize " text(Desc[pn]) " twice on the same object")
  if (!ob_isext(o)) {
    if (EX) return
    return fail("TypeError","Cannot add private element to nonextensible object")
  }
  PrivK[o,pn]="f"; PrivV[o,pn]=v
}

# ------------------------------------------------------------ fields

# an initializer whose whole body is one anonymous function definition names it after the key
function class_anonfn(init,   u,s) {
    if (init in ClsAnon) return ClsAnon[init]
    u=Code[init]; s=Start[u]
    ClsAnon[init]=(Op[s]=="FUNC" && Op[s+1]=="RET" && Fname[A[s]]=="")
    return ClsAnon[init]
}
function class_fieldvalue(self,key,init,   v) {
    if (init==U) return U
    v=invoke(init,self,0)
    if (!EX && T[v]=="function" && class_anonfn(init)) class_setname(v,key,"")
    return v
}
function class_fieldadd(o,key,v) {
    if (PrivName[key]) return class_priv_fieldadd(o,key,v)
    if (!define(o,key,v,"wec") && !EX) fail("TypeError","Cannot define property " ob_kn(key) ", object is not extensible")
}
# InitializeInstanceElements(self, constructor fn)
function class_fields(fn,self,   i,pn,v,k) {
    if (!ClsDef[fn]) return
    for (i=1;i<=ClsPN[fn];i++) {
        pn=ClsPL[fn,i]
        if ((fn,pn,"m") in ClsPF) class_pmadd(self,pn,"m",ClsPF[fn,pn,"m"])
        else {
            if ((fn,pn,"g") in ClsPF) class_pmadd(self,pn,"g",ClsPF[fn,pn,"g"])
            if (!EX && (fn,pn,"s") in ClsPF) class_pmadd(self,pn,"s",ClsPF[fn,pn,"s"])
        }
        if (EX) return
    }
    for (i=1;i<=ClsIN[fn];i++) {
        k=ClsIK[fn,i]
        v=class_fieldvalue(self,k,ClsII[fn,i])
        if (EX) return
        class_fieldadd(self,k,v)
        if (EX) return
    }
}
function class_staticinit(f,   i,v,k) {
    for (i=1;i<=ClsSN[f] && !EX;i++) {
        if (ClsSB[f,i]) { invoke(ClsSI[f,i],f,0); continue }
        k=ClsSK[f,i]
        v=class_fieldvalue(f,k,ClsSI[f,i])
        if (EX) return
        class_fieldadd(f,k,v)
    }
}

# ------------------------------------------------------------ super

function class_superctor(   fn) {
    fn=class_fn_at(FP)
    push(ob_gpo(fn))
}
function class_super_invoke(argc,arr,   i,n,fn,nt,r,j,av) {
    if (arr) {
        av=pop(); n=ALen[av]; i=SP
        for (j=0;j<n;j++) push(get(av,str(j "")))
        argc=n; fn=S[i]
    } else {
        i=SP-argc; fn=S[i]
    }
    if (EX) { SP=i-1; return }
    nt=class_nt_at(FP)
    r=start_call(fn,U,i,argc,nt,i-1,0)
    if (r) { SP=i-1; push(r) }
}
function class_superbind(   fn,r) {
    r=pop()
    if (EX) return
    fn=class_fn_at(FP)
    class_bindthis(r)
    if (EX) return
    class_fields(fn,r)
    if (EX) return
    push(r)
}
function class_superprop(   k,t,h,home,base) {
    k=pop()
    t=pop()
    if (EX) return
    home=HomeObject[class_fn_at(FP)]
    if (!home) { fail("SyntaxError","'super' keyword unexpected here"); return }
    base=ob_gpo(home)
    if (EX) return
    if (T[k]!="object" && T[k]!="function") {
        k=tokey(k)
        if (EX) return
    }
    h=alloc("superref"); SupThis[h]=t; SupBase[h]=base
    push(k); Ref[SP]="super"; Base[SP]=h
}
function class_super_get(h,k) {
    if (SupBase[h]==NIL) return fail("TypeError","Cannot read properties of null (reading '" ob_kn(k) "')")
    return ob_get(SupBase[h],k,SupThis[h])
}
function class_super_put(h,k,v,strict,   ok) {
    if (SupBase[h]==NIL) return fail("TypeError","Cannot set properties of null (setting '" ob_kn(k) "')")
    ok=ob_set(SupBase[h],k,v,SupThis[h])
    if (!EX && !ok && strict) fail("TypeError","Cannot assign to read only property '" ob_kn(k) "' of object")
    return v
}
function class_super_self(h) { return SupThis[h] }
function class_super_delete() { return fail("ReferenceError","Unsupported reference to 'super'") }
# iteration.awk -- iterator records, for-in key iterators, spread, rest, templates.
#
# Iterator record (a JS id of an internal object, never exposed to scripts):
#   IterObj[r] iterator object, IterNext[r] cached next method, IterDone[r] 1 once
#   exhausted/closed/failed, IterAsync[r] 1 for async iterators (GETITER a=1),
#   IterSync[r] 1 when an async record wraps a sync iterator (AsyncFromSyncIterator).
# API: iter_open(o) -> rec (U with EX set on failure); iter_step(rec) -> value id, or 0
#   when done or on error (EX tells which); iter_close(rec) (IteratorClose with a
#   normal completion: errors from `return` and a non-object result throw).
# iter_op(op,a,b) executes one instruction; returns 1 when `op` is handled here.
#
# Ops beyond parse.awk's header, for for-await and async close (the compiler awaits):
#   ITERCALL b    rec -> rec, result   b="" calls next, b="return" calls return.
#                 Async record: the raw method result (compiler emits AWAIT next).
#                 Sync-wrapped record: promise for the awaited value, the done flag
#                 is stashed in the record.  Missing `return` pushes undefined.
#   ITERRES a=pc  rec, awaited -> rec, value   or, when done, rec and jump to a.
#   ITERCHK       rec, awaited -> same         TypeError unless awaited is an object
#                 (skipped for sync-wrapped records and a missing `return`); after
#                 ITERCALL b="return" + AWAIT.  Marks the record done.

function it_open(v, async,   m, it, r, sync) {
    if (v == U || v == NIL) { fail("TypeError", "value is not iterable"); return U }
    sync = 0
    if (async) {
        m = get(v, W["asyncIterator"])
        if (EX || FAULT) return U
        if (m == U || m == NIL) { sync = 1; m = get(v, W["iterator"]) }
    } else m = get(v, W["iterator"])
    if (EX || FAULT) return U
    if (!callable(m)) { fail("TypeError", "value is not iterable"); return U }
    it = invoke(m, v, 0)
    if (EX || FAULT) return U
    if (!isobj(it)) { fail("TypeError", "iterator is not an object"); return U }
    r = obj(NIL, "IteratorRecord")
    IterObj[r] = it; IterDone[r] = 0; IterAsync[r] = async ? 1 : 0; IterSync[r] = sync
    IterNext[r] = get(it, str("next"))
    if (EX || FAULT) return U
    return r
}
function iter_open(o) { return it_open(o, 0) }

function iter_step(r,   x, d, v) {
    if (IterDone[r]) return 0
    x = invoke(IterNext[r], IterObj[r], 0)
    if (EX || FAULT) { IterDone[r] = 1; return 0 }
    if (!isobj(x)) { IterDone[r] = 1; fail("TypeError", "iterator result is not an object"); return 0 }
    d = get(x, str("done"))
    if (EX || FAULT) { IterDone[r] = 1; return 0 }
    if (truth(d)) { IterDone[r] = 1; return 0 }
    v = get(x, str("value"))
    if (EX || FAULT) { IterDone[r] = 1; return 0 }
    return v
}

function async_sync_react(f,x,rejected,   a,d) {
    a=AsyncSyncP[f]; d=AsyncSyncDone[f]
    delete AsyncSyncP[f]; delete AsyncSyncDone[f]
    if (rejected) promise_settle(a,1,x)
    else promise_settle(a,0,gen_result(x,d))
    return U
}
function it_reject_ex(r,   e,p) {
    e=EX; EX=0; p=promise_new(); promise_settle(p,1,e); IterDone[r]=1; return p
}
function it_reject_type(r,msg,   p) {
    p=promise_new(); promise_settle(p,1,js_error("TypeError",str(msg))); IterDone[r]=1; return p
}
function iter_close(r,   m, x) {
    IterDone[r] = 1
    m = get(IterObj[r], str("return"))
    if (EX || FAULT) return
    if (m == U || m == NIL) return
    x = invoke(m, IterObj[r], 0)
    if (EX || FAULT) return
    if (!isobj(x)) fail("TypeError", "iterator return result is not an object")
}

# Close while a throw completion is pending: all errors from `return` are discarded.
function it_close_quiet(r,   e) {
    e = EX; EX = 0
    iter_close(r)
    if (!FAULT) EX = e
}

# CopyDataProperties(target, src, excluded set id or 0)
function it_copy(target, src, ex,   from, ks, n, i, k, v) {
    if (src == U || src == NIL) return
    from = ob_toobject(src)
    if (EX || FAULT) return
    ks = keys(from, 0, 1)
    if (EX || FAULT) return
    n = ALen[ks]
    for (i = 0; i < n; i++) {
        k = ob_el(ks, i)
        if (ex && (ex, k) in ItEx) continue
        if (!ob_getown(from, k)) { if (EX) return; continue }
        if (!index(ObF, "e")) continue
        v = get(from, k)
        if (EX || FAULT) return
        define(target, k, v, "wec")
    }
}

function it_template(site,   n, i, cooked, raw, k) {
    k = R SUBSEP site
    if (k in ItTpl) return ItTpl[k]
    cooked = array(); raw = array()
    n = Tpl[site]
    for (i = 1; i <= n; i++) { append(cooked, TplCooked[site, i]); append(raw, TplRaw[site, i]) }
    ob_setlevel(raw, "frozen")
    define(cooked, str("raw"), raw, "")
    ob_setlevel(cooked, "frozen")
    return ItTpl[k] = cooked
}

# for-in: ForCur[it] object whose own keys are being visited, ForKeys[it] its key list
# (0 until loaded), ForIdx[it] next index, ForSeen[it,key] already produced/shadowed.
function it_forin(v,   it) {
    it = obj(NIL, "ForInIterator")
    ForKeys[it] = 0; ForIdx[it] = 0
    if (v == U || v == NIL) ForCur[it] = NIL
    else {
        ForCur[it] = ob_toobject(v)
        if (EX) return U
    }
    return it
}
# Next key id or 0.
function it_forin_next(it,   c, ks, k, f) {
    while (1) {
        c = ForCur[it]
        if (c == NIL) return 0
        if (!ForKeys[it]) {
            ks = keys(c, 0, 0)
            if (EX || FAULT) return 0
            ForKeys[it] = ks; ForIdx[it] = 0
        }
        ks = ForKeys[it]
        if (ForIdx[it] >= ALen[ks]) {
            ForCur[it] = ob_gpo(c)
            if (EX || FAULT) return 0
            ForKeys[it] = 0
            continue
        }
        k = ob_el(ks, ForIdx[it]++)
        if ((it, k) in ForSeen) continue
        if (!ob_getown(c, k)) { if (EX) return 0; continue }
        f = ObF
        ForSeen[it, k] = 1
        if (index(f, "e")) return k
    }
}

function iter_op(op, a, b,   r, v, w, i, it, ks, n, k, id, d) {
    if (op == "GETITER") {
        v = pop(); if (EX) return 1
        r = it_open(v, a == 1)
        push(r)
    } else if (op == "ITERSTEP") {
        r = S[SP - a]
        v = iter_step(r)
        push(v ? v : U)
    } else if (op == "ITERREST") {
        r = S[SP - a]; ks = array()
        while ((v = iter_step(r)) != 0) append(ks, v)
        push(ks)
    } else if (op == "ITERNEXT") {
        r = S[SP]
        v = iter_step(r)
        if (v) push(v)
        else if (EX) push(U)
        else PC[FP] = a
    } else if (op == "ITERCLOSE") {
        r = S[SP]; SP--
        if (!IterDone[r]) iter_close(r)
    } else if (op == "ITERFIN") {
        id = S[SP]; r = S[SP - 1]
        if (!IterDone[r]) {
            if (AbruptKind[id] == "throw") it_close_quiet(r)
            else iter_close(r)
        }
        SP--; S[SP] = id; Ref[SP] = ""
    } else if (op == "ITERCALL") {
        r = S[SP]; ItMissing[r] = 0
        if (b == "return") {
            v = get(IterObj[r], str("return"))
            if (EX || FAULT) {
                if (IterSync[r] && !FAULT) { push(it_reject_ex(r)); return 1 }
                push(U); return 1
            }
            if (v == U || v == NIL) { ItMissing[r] = 1; IterDone[r] = 1; push(U); return 1 }
            IterDone[r] = 1
        } else v = IterNext[r]
        w = invoke(v, IterObj[r], 0)
        if (EX || FAULT) {
            if (IterSync[r] && !FAULT) { push(it_reject_ex(r)); return 1 }
            IterDone[r] = 1; push(U); return 1
        }
        if (IterSync[r]) {
            if (!isobj(w)) { push(it_reject_type(r, "iterator result is not an object")); return 1 }
            d = truth(get(w, str("done")))
            if (EX || FAULT) { if (!FAULT) push(it_reject_ex(r)); else push(U); return 1 }
            k = get(w, str("value"))
            if (EX || FAULT) { if (!FAULT) push(it_reject_ex(r)); else push(U); return 1 }
            ItPendDone[r] = d
            w = promise_resolve_c(I[R, "Promise"], k)
            if (EX || FAULT) { if (!FAULT) push(it_reject_ex(r)); else push(U); return 1 }
            a = promise_new()
            yes = native("asyncsync.ok", "", 1); no = native("asyncsync.fail", "", 1)
            AsyncSyncP[yes] = AsyncSyncP[no] = a; AsyncSyncDone[yes] = d
            promise_react(w, yes, no, 0)
            w = a
        }
        push(w)
    } else if (op == "ITERRES") {
        r = S[SP - 1]; v = S[SP]
        if (!isobj(v)) { IterDone[r] = 1; fail("TypeError", "iterator result is not an object"); return 1 }
        d = truth(get(v, str("done")))
        if (!EX && !d) w = get(v, str("value"))
        if (EX || FAULT) { IterDone[r] = 1; return 1 }
        if (d) { IterDone[r] = 1; SP--; PC[FP] = a }
        else { S[SP] = w; Ref[SP] = "" }
    } else if (op == "ITERCHK") {
        r = S[SP - 1]
        if (!IterSync[r] && !ItMissing[r] && !isobj(S[SP])) fail("TypeError", "iterator return result is not an object")
    } else if (op == "FORIN") {
        v = pop(); if (EX) return 1
        push(it_forin(v))
    } else if (op == "FORINNEXT") {
        k = it_forin_next(S[SP])
        if (k) push(k)
        else if (EX) push(U)
        else PC[FP] = a
    } else if (op == "SPREAD") {
        v = pop(); if (EX) return 1
        ks = S[SP]
        r = iter_open(v)
        if (EX || FAULT) return 1
        while ((w = iter_step(r)) != 0) append(ks, w)
    } else if (op == "SPREADOBJ") {
        v = pop(); if (EX) return 1
        it_copy(S[SP], v, 0)
    } else if (op == "PROTO") {
        v = pop(); if (EX) return 1
        if (isobj(v) || v == NIL) Proto[S[SP]] = v
    } else if (op == "OBJREST") {
        ks = pop(); v = pop(); if (EX) return 1
        id = ++ItExN
        n = ALen[ks]
        for (i = 0; i < n; i++) {
            k = tokey(ob_el(ks, i))
            if (EX) return 1
            ItEx[id, k] = 1
        }
        r = obj(I[R, "Object.prototype"], "Object")
        it_copy(r, v, id)
        push(r)
    } else if (op == "TEMPLATE") {
        push(it_template(a))
    } else return 0
    return 1
}
# Promises: states, reactions, the FIFO job queue, constructor, statics and combinators.
#
# Exported API:
#   promise_init()                           install methods/statics on the realm's Promise
#   promise_call(name,self,argc,base,nt)     builtin dispatch; 0 when `name` is not a Promise builtin
#   promise_new()                            fresh pending %Promise%
#   promise_settle(p,rejected,value)         FulfillPromise/RejectPromise (no thenable handling)
#   promise_resolve(value)                   PromiseResolve(%Promise%,value); 0 with EX set on abrupt
#   promise_then(p,yesFn,noFn)               PerformPromiseThen on %Promise% machinery; returns the derived
#                                            promise. Handler 0 means pass-through.
#   job_enqueue_call(fn,self,argc,a,b)       FIFO job calling fn(self,a,b)
#   drain_jobs()                             run queued jobs; stops with EX set when a job throws
# Private state is prefixed Promise*, private functions promise_*.

function promise_init(   p,pp,g) {
    p=I[R,"Promise"]; pp=I[R,"Promise.prototype"]
    method(p,"all","Promise.all",1); method(p,"allSettled","Promise.allSettled",1)
    method(p,"any","Promise.any",1); method(p,"race","Promise.race",1)
    method(p,"allKeyed","Promise.allKeyed",1); method(p,"allSettledKeyed","Promise.allSettledKeyed",1)
    method(p,"reject","Promise.reject",1); method(p,"resolve","Promise.resolve",1)
    method(p,"try","Promise.try",1); method(p,"withResolvers","Promise.withResolvers",0)
    g=native("PromiseSpecies","get [Symbol.species]",0)
    accessor(p,W["species"],g,U,"c")
    method(pp,"catch","Promise.prototype.catch",1); method(pp,"finally","Promise.prototype.finally",1)
    method(pp,"then","Promise.prototype.then",2)
    define(pp,W["toStringTag"],str("Promise"),"c")
}

# ---- promise objects ----

function promise_alloc(proto,   p) {
    p=obj(proto,"Promise")
    PromiseState[p]="pending"; PromiseResult[p]=U; PromiseHandled[p]=0; PromiseRN[p]=0
    return p
}
function promise_new() { return promise_alloc(I[R,"Promise.prototype"]) }

function promise_settle(p,rejected,value,   i,n) {
    if (PromiseState[p]!="pending") return 0
    PromiseState[p]=rejected ? "rejected" : "fulfilled"; PromiseResult[p]=value
    n=PromiseRN[p]; PromiseRN[p]=0
    for (i=1;i<=n;i++) {
        promise_enqueue(1,PromiseR[p,i],rejected,value,0)
        delete PromiseR[p,i]
    }
    return 0
}

# ResolvePromise: the body shared by resolve functions and thenable jobs' callers.
function promise_resolve_into(p,x,   th,e) {
    if (x==p) {
        promise_settle(p,1,promise_error("TypeError","a promise cannot be resolved with itself"))
        return
    }
    if (!isobj(x)) { promise_settle(p,0,x); return }
    th=get(x,str("then"))
    if (EX) { e=EX; EX=0; promise_settle(p,1,e); return }
    if (!callable(th)) { promise_settle(p,0,x); return }
    promise_enqueue(2,p,x,th,0)
}
function promise_error(name,msg) { return js_error(name,str(msg)) }

# CreateResolvingFunctions: returns the resolve function, sets PromiseRejFn.
function promise_resolving(p,   a,res,rej) {
    a=++PromiseAlreadyN; PromiseAlready[a]=0
    res=native("PromiseResolveFunction","",1); rej=native("PromiseRejectFunction","",1)
    PromiseFnP[res]=PromiseFnP[rej]=p; PromiseFnA[res]=PromiseFnA[rej]=a
    PromiseRejFn=rej
    return res
}

# ---- reactions and jobs ----

function promise_react(p,yes,no,cap,   r,s) {
    r=++PromiseReactionN
    PromiseYes[r]=yes; PromiseNo[r]=no; PromiseReactionCap[r]=cap
    s=PromiseState[p]
    if (s=="pending") PromiseR[p,++PromiseRN[p]]=r
    else promise_enqueue(1,r,s=="rejected",PromiseResult[p],0)
    PromiseHandled[p]=1
}
function promise_then(p,yes,no,   cap) {
    cap=promise_cap_internal()
    promise_react(p,yes,no,cap)
    return PromiseCapP[cap]
}
function promise_enqueue(kind,a,b,c,d,   j) {
    j=++PromiseJobTail
    PromiseJobKind[j]=kind; PromiseJobA[j]=a; PromiseJobB[j]=b; PromiseJobC[j]=c; PromiseJobD[j]=d
}
function job_enqueue_call(fn,self,argc,a,b,   j) {
    promise_enqueue(3,fn,self,a,b)
    PromiseJobArgc[PromiseJobTail]=argc
}
function drain_jobs(   j,k,a,b,c,d,n,rej) {
    while (PromiseJobHead<PromiseJobTail) {
        j=++PromiseJobHead
        k=PromiseJobKind[j]; a=PromiseJobA[j]; b=PromiseJobB[j]; c=PromiseJobC[j]; d=PromiseJobD[j]
        delete PromiseJobKind[j]; delete PromiseJobA[j]; delete PromiseJobB[j]
        delete PromiseJobC[j]; delete PromiseJobD[j]
        if (k==1) promise_run_reaction(a,b,c)
        else if (k==2) promise_run_thenable(a,b,c)
        else {
            n=PromiseJobArgc[j]; delete PromiseJobArgc[j]
            invoke(a,b,n,c,d)
        }
        if (EX || FAULT) return
        gc_job_end()
    }
}
function promise_run_reaction(r,rejected,x,   h,cap,bad,v) {
    h=rejected ? PromiseNo[r] : PromiseYes[r]
    cap=PromiseReactionCap[r]
    delete PromiseYes[r]; delete PromiseNo[r]; delete PromiseReactionCap[r]
    if (h) {
        v=invoke(h,U,1,x)
        if (FAULT) return
        bad=EX!=0
        if (bad) { v=EX; EX=0 }
    } else { v=x; bad=rejected }
    if (!cap) { if (bad) EX=v; return }
    if (bad) promise_cap_reject(cap,v)
    else promise_cap_resolve(cap,v)
}
function promise_run_thenable(p,x,th,   res,rej,e) {
    res=promise_resolving(p); rej=PromiseRejFn
    invoke(th,x,2,res,rej)
    if (EX) { e=EX; EX=0; invoke(rej,U,1,e) }
}

# ---- capabilities ----
# CapRes==0 marks an internal capability on a %Promise% that no script can observe.

function promise_cap_internal(   c) {
    c=++PromiseCapN
    PromiseCapP[c]=promise_new(); PromiseCapRes[c]=0; PromiseCapRej[c]=0
    return c
}
# NewPromiseCapability(C); returns 0 with EX set on failure. `exposed` forces real
# resolve/reject function objects (needed when they are handed to script code).
function promise_cap(C,exposed,   c,p,e) {
    if (!isctor(C)) { fail("TypeError","not a constructor"); return 0 }
    if (C==I[R,"Promise"]) {
        if (!exposed) return promise_cap_internal()
        c=++PromiseCapN
        PromiseCapP[c]=p=promise_new()
        PromiseCapRes[c]=promise_resolving(p); PromiseCapRej[c]=PromiseRejFn
        return c
    }
    c=++PromiseCapN
    PromiseCapRes[c]=U; PromiseCapRej[c]=U
    e=native("PromiseCapabilityExecutor","",2); PromiseExecCap[e]=c
    p=vm_construct(C,C,1,e)
    if (EX || FAULT) return 0
    if (!callable(PromiseCapRes[c]) || !callable(PromiseCapRej[c])) {
        fail("TypeError","promise capability functions are not callable"); return 0
    }
    PromiseCapP[c]=p
    return c
}
function promise_cap_resolve(c,v) {
    if (PromiseCapRes[c]==0) promise_resolve_into(PromiseCapP[c],v)
    else return invoke(PromiseCapRes[c],U,1,v)
    return U
}
function promise_cap_reject(c,v) {
    if (PromiseCapRej[c]==0) promise_settle(PromiseCapP[c],1,v)
    else return invoke(PromiseCapRej[c],U,1,v)
    return U
}
# IfAbruptRejectPromise: convert the pending exception into a rejection.
function promise_reject_abrupt(c,   v) {
    if (FAULT) return U
    v=EX; EX=0
    promise_cap_reject(c,v)
    if (EX || FAULT) return U
    return PromiseCapP[c]
}

# PromiseResolve(C,x); 0 with EX set on failure.
function promise_resolve_c(C,x,   xc,cap) {
    if (x in PromiseState) {
        xc=get(x,str("constructor"))
        if (EX || FAULT) return 0
        if (same(xc,C)) return x
    }
    cap=promise_cap(C,0)
    if (!cap) return 0
    promise_cap_resolve(cap,x)
    if (EX || FAULT) return 0
    return PromiseCapP[cap]
}
function promise_resolve(x) { return promise_resolve_c(I[R,"Promise"],x) }

function promise_species(o,def,   C,s) {
    C=get(o,str("constructor"))
    if (EX || FAULT) return 0
    if (C==U) return def
    if (!isobj(C)) { fail("TypeError","constructor is not an object"); return 0 }
    s=get(C,W["species"])
    if (EX || FAULT) return 0
    if (s==U || s==NIL) return def
    if (isctor(s)) return s
    fail("TypeError","species is not a constructor")
    return 0
}

# GetV + Call
function promise_invoke(o,name,argc,a,b,   f) {
    if (o==U || o==NIL) return fail("TypeError","cannot read property of " text(tostr(o)))
    f=get(o,str(name))
    if (EX || FAULT) return U
    return invoke(f,o,argc,a,b)
}

# ---- builtin dispatch ----

function promise_call(name,self,argc,base,nt,   x,y,p,c,C,v,e,res,rej,a,cap,yes,no,o,f,k) {
    if (substr(name,1,7)!="Promise") return 0
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="Promise") return promise_construct(x,nt)
    if (name=="PromiseResolveFunction" || name=="PromiseRejectFunction") {
        a=PromiseFnA[ActiveFn]
        if (PromiseAlready[a]) return U
        PromiseAlready[a]=1
        if (name=="PromiseResolveFunction") promise_resolve_into(PromiseFnP[ActiveFn],x)
        else promise_settle(PromiseFnP[ActiveFn],1,x)
        return U
    }
    if (name=="PromiseCapabilityExecutor") {
        c=PromiseExecCap[ActiveFn]
        if (PromiseCapRes[c]!=U || PromiseCapRej[c]!=U) return fail("TypeError","promise capability already set")
        PromiseCapRes[c]=x; PromiseCapRej[c]=y
        return U
    }
    if (name=="PromiseSpecies") return self
    if (name=="PromiseElement") return promise_element_call(ActiveFn,x)
    if (name=="PromiseFinally") return promise_finally_call(ActiveFn,x)
    if (name=="PromiseThunk") {
        if (PromiseThunkThrow[ActiveFn]) { EX=PromiseThunkValue[ActiveFn]; return U }
        return PromiseThunkValue[ActiveFn]
    }
    if (name=="Promise.prototype.then") {
        if (!(self in PromiseState)) return fail("TypeError","Promise.prototype.then called on incompatible receiver")
        C=promise_species(self,I[R,"Promise"])
        if (!C) return U
        cap=promise_cap(C,0)
        if (!cap) return U
        yes=callable(x) ? x : 0; no=callable(y) ? y : 0
        promise_react(self,yes,no,cap)
        return PromiseCapP[cap]
    }
    if (name=="Promise.prototype.catch") return promise_invoke(self,"then",2,U,x)
    if (name=="Promise.prototype.finally") return promise_finally(self,x)
    if (name=="Promise.resolve") {
        if (!isobj(self)) return fail("TypeError","Promise.resolve called on non-object")
        v=promise_resolve_c(self,x)
        return v ? v : U
    }
    if (name=="Promise.reject") {
        cap=promise_cap(self,0)
        if (!cap) return U
        promise_cap_reject(cap,x)
        if (EX || FAULT) return U
        return PromiseCapP[cap]
    }
    if (name=="Promise.withResolvers") {
        cap=promise_cap(self,1)
        if (!cap) return U
        o=obj(I[R,"Object.prototype"],"Object")
        define(o,str("promise"),PromiseCapP[cap],"wec")
        define(o,str("resolve"),PromiseCapRes[cap],"wec")
        define(o,str("reject"),PromiseCapRej[cap],"wec")
        return o
    }
    if (name=="Promise.try") return promise_try(self,argc,base)
    if (name=="Promise.all") return promise_combine("all",self,x)
    if (name=="Promise.allSettled") return promise_combine("allSettled",self,x)
    if (name=="Promise.any") return promise_combine("any",self,x)
    if (name=="Promise.race") return promise_combine("race",self,x)
    if (name=="Promise.allKeyed") return promise_combine("allKeyed",self,x)
    if (name=="Promise.allSettledKeyed") return promise_combine("allSettledKeyed",self,x)
    return 0
}

function promise_construct(executor,nt,   proto,p,res,rej,e) {
    if (!nt) return fail("TypeError","Promise constructor requires 'new'")
    if (!callable(executor)) return fail("TypeError","Promise executor is not callable")
    proto=ordinary_proto(nt,"Promise.prototype")
    if (EX || FAULT) return U
    p=promise_alloc(proto)
    res=promise_resolving(p); rej=PromiseRejFn
    invoke(executor,U,2,res,rej)
    if (EX) { e=EX; EX=0; invoke(rej,U,1,e) }
    return p
}

# Promise.prototype.finally
function promise_finally(p,onFinally,   C,t,c) {
    if (!isobj(p)) return fail("TypeError","Promise.prototype.finally called on non-object")
    C=promise_species(p,I[R,"Promise"])
    if (!C) return U
    if (!callable(onFinally)) return promise_invoke(p,"then",2,onFinally,onFinally)
    t=native("PromiseFinally","",1); c=native("PromiseFinally","",1)
    PromiseFinFn[t]=PromiseFinFn[c]=onFinally
    PromiseFinC[t]=PromiseFinC[c]=C
    PromiseFinCatch[t]=0; PromiseFinCatch[c]=1
    return promise_invoke(p,"then",2,t,c)
}
function promise_finally_call(f,x,   r,pr,thunk) {
    r=invoke(PromiseFinFn[f],U,0)
    if (EX || FAULT) return U
    pr=promise_resolve_c(PromiseFinC[f],r)
    if (!pr) return U
    thunk=native("PromiseThunk","",0)
    PromiseThunkValue[thunk]=x; PromiseThunkThrow[thunk]=PromiseFinCatch[f]
    return promise_invoke(pr,"then",1,thunk)
}

# Promise.try(callback, ...args)
function promise_try(C,argc,base,   cap,fn,v,e) {
    if (!isobj(C)) return fail("TypeError","Promise.try called on non-object")
    fn=arg(base,argc,1)
    v=vm_apply(fn,U,base+1,argc>0 ? argc-1 : 0,0)
    if (FAULT) return U
    if (!EX) {
        v=promise_resolve_c(C,v)
        return v ? v : U
    }
    e=EX; EX=0
    cap=promise_cap(C,0)
    if (!cap) return U
    promise_cap_reject(cap,e)
    if (EX || FAULT) return U
    return PromiseCapP[cap]
}

# ---- iteration (GetIterator / IteratorStepValue / IteratorClose) ----

function promise_iter_open(v,   m,it,nx,i) {
    if (v==U || v==NIL) { fail("TypeError","value is not iterable"); return 0 }
    m=get(v,W["iterator"])
    if (EX || FAULT) return 0
    if (!callable(m)) { fail("TypeError","value is not iterable"); return 0 }
    it=invoke(m,v,0)
    if (EX || FAULT) return 0
    if (!isobj(it)) { fail("TypeError","iterator is not an object"); return 0 }
    nx=get(it,str("next"))
    if (EX || FAULT) return 0
    i=++PromiseIterN
    PromiseIterObj[i]=it; PromiseIterNext[i]=nx; PromiseIterDone[i]=0
    return i
}
# Next value id; 0 when exhausted (Done set) or on error (EX set, Done set).
function promise_iter_step(i,   r,d,v) {
    r=invoke(PromiseIterNext[i],PromiseIterObj[i],0)
    if (EX || FAULT) { PromiseIterDone[i]=1; return 0 }
    if (!isobj(r)) { PromiseIterDone[i]=1; fail("TypeError","iterator result is not an object"); return 0 }
    d=get(r,str("done"))
    if (EX || FAULT) { PromiseIterDone[i]=1; return 0 }
    if (truth(d)) { PromiseIterDone[i]=1; return 0 }
    v=get(r,str("value"))
    if (EX || FAULT) { PromiseIterDone[i]=1; return 0 }
    return v
}
# IteratorClose with a pending throw completion: errors from `return` are discarded.
function promise_iter_close(i,   e,m) {
    e=EX; EX=0
    m=get(PromiseIterObj[i],str("return"))
    if (!EX && !FAULT && m!=U && m!=NIL) invoke(m,PromiseIterObj[i],0)
    EX=e
}

# ---- combinators ----
# kind: all allSettled any race allKeyed allSettledKeyed

function promise_combine(kind,C,iterable,   cap,res,it,rec,ok) {
    cap=promise_cap(C,1)
    if (!cap) return U
    res=get(C,str("resolve"))
    if (!EX && !FAULT && !callable(res)) fail("TypeError","Promise resolve is not callable")
    if (EX || FAULT) return promise_reject_abrupt(cap)
    rec=++PromiseRecN
    PromiseRecKind[rec]=kind; PromiseRecCap[rec]=cap
    PromiseCount[rec]=0; PromiseRemaining[rec]=1
    if (kind ~ /Keyed$/) {
        if (!isobj(iterable)) {
            fail("TypeError","Promise.allKeyed requires an object")
            return promise_reject_abrupt(cap)
        }
        ok=promise_keyed_loop(kind,C,cap,iterable,res,rec)
    } else {
        it=promise_iter_open(iterable)
        if (!it) return promise_reject_abrupt(cap)
        ok=promise_iter_loop(kind,C,cap,it,res,rec)
        if (!ok && !PromiseIterDone[it]) promise_iter_close(it)
    }
    if (!ok) return promise_reject_abrupt(cap)
    return PromiseCapP[cap]
}

function promise_iter_loop(kind,C,cap,it,res,rec,   v) {
    for (;;) {
        v=promise_iter_step(it)
        if (!v) {
            if (EX || FAULT) return 0
            return promise_combine_end(rec)
        }
        if (!promise_combine_item(kind,C,cap,res,rec,v)) return 0
    }
}

function promise_keyed_loop(kind,C,cap,src,res,rec,   ks,n,i,k,v) {
    ks=keys(src,0,1)
    if (EX || FAULT) return 0
    n=ALen[ks]
    for (i=0;i<n;i++) {
        k=get(ks,str(i ""))
        if (EX || FAULT) return 0
        if (!promise_enumerable(src,k)) {
            if (EX || FAULT) return 0
            continue
        }
        v=get(src,k)
        if (EX || FAULT) return 0
        PromiseKey[rec,PromiseCount[rec]]=k
        if (!promise_combine_item(kind,C,cap,res,rec,v)) return 0
    }
    return promise_combine_end(rec)
}
# [[GetOwnProperty]](k) is enumerable; own() leaves the attribute flags in ObF
function promise_enumerable(o,k) {
    if (!own(o,k) || EX) return 0
    return index(ObF,"e")>0
}

# One element: placeholder, resolve through C.resolve, subscribe with the kind's callbacks.
function promise_combine_item(kind,C,cap,res,rec,v,   idx,np,f1,f2,cell,th) {
    idx=PromiseCount[rec]
    if (kind!="race") { PromiseVal[rec,idx]=U; PromiseCount[rec]=idx+1 }
    np=invoke(res,C,1,v)
    if (EX || FAULT) return 0
    if (kind=="race") { f1=PromiseCapRes[cap]; f2=PromiseCapRej[cap] }
    else {
        cell=++PromiseCellN; PromiseCell[cell]=0
        if (kind=="all" || kind=="allKeyed") { f1=promise_element(rec,idx,cell,"value"); f2=PromiseCapRej[cap] }
        else if (kind=="any") { f1=PromiseCapRes[cap]; f2=promise_element(rec,idx,cell,"reason") }
        else { f1=promise_element(rec,idx,cell,"fulfilled"); f2=promise_element(rec,idx,cell,"rejected") }
        PromiseRemaining[rec]++
    }
    promise_invoke(np,"then",2,f1,f2)
    return !(EX || FAULT)
}
function promise_element(rec,idx,cell,mode,   f) {
    f=native("PromiseElement","",1)
    PromiseElRec[f]=rec; PromiseElIdx[f]=idx; PromiseElCell[f]=cell; PromiseElMode[f]=mode
    return f
}
function promise_element_call(f,x,   rec,mode,o,cap) {
    if (PromiseCell[PromiseElCell[f]]) return U
    PromiseCell[PromiseElCell[f]]=1
    rec=PromiseElRec[f]; mode=PromiseElMode[f]
    if (mode=="fulfilled" || mode=="rejected") {
        o=obj(I[R,"Object.prototype"],"Object")
        define(o,str("status"),str(mode),"wec")
        define(o,str(mode=="fulfilled" ? "value" : "reason"),x,"wec")
        x=o
    }
    PromiseVal[rec,PromiseElIdx[f]]=x
    if (--PromiseRemaining[rec]) return U
    cap=PromiseRecCap[rec]
    if (PromiseRecKind[rec]=="any") return invoke(PromiseCapRej[cap],U,1,promise_combine_result(rec))
    return invoke(PromiseCapRes[cap],U,1,promise_combine_result(rec))
}
# Iteration finished: drop the initial remaining count and settle if everything is in.
# For `any` the aggregate rejection is an abrupt completion, as in PerformPromiseAny.
function promise_combine_end(rec,   kind,cap) {
    kind=PromiseRecKind[rec]; cap=PromiseRecCap[rec]
    if (kind=="race") return 1
    if (--PromiseRemaining[rec]) return 1
    if (kind=="any") { EX=promise_combine_result(rec); return 0 }
    invoke(PromiseCapRes[cap],U,1,promise_combine_result(rec))
    return !(EX || FAULT)
}
# Build the settled aggregate: array, keyed object or AggregateError; frees the slots.
function promise_combine_result(rec,   kind,n,i,o,a) {
    kind=PromiseRecKind[rec]; n=PromiseCount[rec]
    if (kind ~ /Keyed$/) o=obj(NIL,"Object")
    else o=array()
    for (i=0;i<n;i++) {
        if (kind ~ /Keyed$/) { define(o,PromiseKey[rec,i],PromiseVal[rec,i],"wec"); delete PromiseKey[rec,i] }
        else append(o,PromiseVal[rec,i])
        delete PromiseVal[rec,i]
    }
    if (kind!="any") return o
    a=obj(I[R,"AggregateError.prototype"],"Error")
    define(a,str("errors"),o,"wc")
    return a
}
# Array and String built-ins (everything except the RegExp-driven String methods
# and the String constructor, which live elsewhere).  Prefix: seq.

# ---------------------------------------------------------------------------
# Initialization
# ---------------------------------------------------------------------------
function seq_init(   ap,sp,ar,st,ip,aip,sip,u,i,n,names,wsl) {
    SeqKLength=str("length"); SeqKConstructor=str("constructor"); SeqKValue=str("value")
    SeqKDone=str("done"); SeqKNext=str("next"); SeqKReturn=str("return"); SeqKRaw=str("raw")
    SeqKJoin=str("join"); SeqKToLocale=str("toLocaleString"); SeqKPrototype=str("prototype")
    SeqKZero=str("0")
    SeqMax=9007199254740991
    if (!SeqReady) {
        SeqReady=1
        n=split("0009 000b 000c 0020 00a0 feff 1680 2000 2001 2002 2003 2004 2005 2006 2007 2008 2009 200a 202f 205f 3000 000a 000d 2028 2029",wsl," ")
        for (i=1;i<=n;i++) SeqWS[wsl[i]]=1
        for (i=65;i<=90;i++) {
            SeqLoTab[sprintf("%04x",i)]=sprintf("%04x",i+32)
            SeqUpTab[sprintf("%04x",i+32)]=sprintf("%04x",i)
        }
    }
    ap=I[R,"Array.prototype"]; ar=I[R,"Array"]; sp=I[R,"String.prototype"]; st=I[R,"String"]
    ip=I[R,"Iterator.prototype"]
    SeqObjToString[R]=get(I[R,"Object.prototype"],str("toString"))

    # Array statics
    method(ar,"isArray","Array.isArray",1); method(ar,"of","Array.of",0)
    method(ar,"from","Array.from",1); method(ar,"fromAsync","Array.fromAsync",1)
    accessor(ar,W["species"],native("Array.species","get [Symbol.species]",0),U,"c")

    # Array.prototype
    n=split("at:1 concat:1 copyWithin:2 entries:0 every:1 fill:1 filter:1 find:1 findIndex:1 findLast:1 findLastIndex:1 flat:0 flatMap:1 forEach:1 includes:1 indexOf:1 join:1 keys:0 lastIndexOf:1 map:1 pop:0 push:1 reduce:1 reduceRight:1 reverse:0 shift:0 slice:2 some:1 sort:1 splice:2 toLocaleString:0 toReversed:0 toSorted:1 toSpliced:2 toString:0 unshift:1 values:0 with:2",names," ")
    for (i=1;i<=n;i++) {
        u=index(names[i],":")
        method(ap,substr(names[i],1,u-1),"Array." substr(names[i],1,u-1),substr(names[i],u+1)+0)
    }
    define(ap,W["iterator"],get(ap,str("values")),"wc")
    u=obj(NIL,"Object")
    n=split("at copyWithin entries fill find findIndex findLast findLastIndex flat flatMap includes keys toReversed toSorted toSpliced values",names," ")
    for (i=1;i<=n;i++) define(u,str(names[i]),TRUE,"wec")
    define(ap,W["unscopables"],u,"c")

    aip=I[R,"ArrayIteratorPrototype"]=obj(ip,"Object")
    method(aip,"next","ArrayIterator.next",0)
    define(aip,W["toStringTag"],str("Array Iterator"),"c")

    # String statics and prototype (String itself and valueOf/toString come from core)
    method(st,"fromCharCode","String.fromCharCode",1); method(st,"fromCodePoint","String.fromCodePoint",1)
    method(st,"raw","String.raw",1)
    n=split("at:1 charAt:1 charCodeAt:1 codePointAt:1 concat:1 endsWith:1 includes:1 indexOf:1 isWellFormed:0 lastIndexOf:1 localeCompare:1 normalize:0 padEnd:1 padStart:1 repeat:1 slice:2 startsWith:1 substring:2 substr:2 toLocaleLowerCase:0 toLocaleUpperCase:0 toLowerCase:0 toUpperCase:0 toWellFormed:0 trim:0 trimEnd:0 trimStart:0 anchor:1 big:0 blink:0 bold:0 fixed:0 fontcolor:1 fontsize:1 italics:0 link:1 small:0 strike:0 sub:0 sup:0",names," ")
    for (i=1;i<=n;i++) {
        u=index(names[i],":")
        method(sp,substr(names[i],1,u-1),"String." substr(names[i],1,u-1),substr(names[i],u+1)+0)
    }
    define(sp,str("trimLeft"),get(sp,str("trimStart")),"wc")
    define(sp,str("trimRight"),get(sp,str("trimEnd")),"wc")
    define(sp,W["iterator"],native("String.iterator","[Symbol.iterator]",0),"wc")

    sip=I[R,"StringIteratorPrototype"]=obj(ip,"Object")
    method(sip,"next","StringIterator.next",0)
    define(sip,W["toStringTag"],str("String Iterator"),"c")
}

# ---------------------------------------------------------------------------
# Dispatch
# ---------------------------------------------------------------------------
function seq_call(name,self,argc,base,nt,   p) {
    p=substr(name,1,6)
    if (name=="Array") return seq_array_ctor(argc,base,nt)
    if (p=="Array.") return seq_array_call(substr(name,7),self,argc,base)
    if (p=="String") {
        if (substr(name,7,1)==".") return seq_string_call(substr(name,8),self,argc,base)
        if (name=="StringIterator.next") return seq_si_next(self)
        return 0
    }
    if (name=="ArrayIterator.next") return seq_ai_next(self)
    return 0
}

function seq_array_call(m,self,argc,base) {
    if (m=="isArray") { m=isarray(arg(base,argc,1)); return (EX || FAULT) ? U : bool(m) }
    if (m=="map") return seq_a_map(self,argc,base)
    if (m=="push") return seq_a_push(self,argc,base)
    if (m=="forEach") return seq_a_each(self,argc,base,"forEach")
    if (m=="indexOf") return seq_a_indexof(self,argc,base)
    if (m=="slice") return seq_a_slice(self,argc,base)
    if (m=="join") return seq_a_join(self,argc,base)
    if (m=="concat") return seq_a_concat(self,argc,base)
    if (m=="filter") return seq_a_filter(self,argc,base)
    if (m=="pop") return seq_a_pop(self)
    if (m=="shift") return seq_a_shift(self)
    if (m=="unshift") return seq_a_unshift(self,argc,base)
    if (m=="splice") return seq_a_splice(self,argc,base)
    if (m=="includes") return seq_a_includes(self,argc,base)
    if (m=="every" || m=="some") return seq_a_each(self,argc,base,m)
    if (m=="find" || m=="findIndex" || m=="findLast" || m=="findLastIndex") return seq_a_find(self,argc,base,m)
    if (m=="reduce" || m=="reduceRight") return seq_a_reduce(self,argc,base,m=="reduceRight")
    if (m=="reverse") return seq_a_reverse(self)
    if (m=="sort") return seq_a_sort(self,argc,base)
    if (m=="toSorted") return seq_a_tosorted(self,argc,base)
    if (m=="toReversed") return seq_a_toreversed(self)
    if (m=="toSpliced") return seq_a_tospliced(self,argc,base)
    if (m=="with") return seq_a_with(self,argc,base)
    if (m=="at") return seq_a_at(self,argc,base)
    if (m=="fill") return seq_a_fill(self,argc,base)
    if (m=="copyWithin") return seq_a_copywithin(self,argc,base)
    if (m=="lastIndexOf") return seq_a_lastindexof(self,argc,base)
    if (m=="flat" || m=="flatMap") return seq_a_flat(self,argc,base,m=="flatMap")
    if (m=="keys" || m=="values" || m=="entries") return seq_a_iter(self,m)
    if (m=="toString") return seq_a_tostring(self)
    if (m=="toLocaleString") return seq_a_tolocale(self)
    if (m=="of") return seq_a_of(self,argc,base)
    if (m=="from") return seq_a_from(self,argc,base)
    if (m=="fromAsync") return seq_a_fromasync(self,argc,base)
    if (substr(m,1,2)=="fa") return seq_fa_call(m,argc,base)
    if (m=="species") return self
    return 0
}

function seq_string_call(m,self,argc,base) {
    if (m=="charAt") return seq_s_charat(self,argc,base)
    if (m=="charCodeAt") return seq_s_charcodeat(self,argc,base)
    if (m=="indexOf") return seq_s_indexof(self,argc,base)
    if (m=="slice") return seq_s_slice(self,argc,base)
    if (m=="substring") return seq_s_substring(self,argc,base)
    if (m=="toLowerCase" || m=="toLocaleLowerCase") return seq_s_case(self,"lower")
    if (m=="toUpperCase" || m=="toLocaleUpperCase") return seq_s_case(self,"upper")
    if (m=="concat") return seq_s_concat(self,argc,base)
    if (m=="startsWith" || m=="endsWith" || m=="includes") return seq_s_contains(self,argc,base,m)
    if (m=="trim" || m=="trimStart" || m=="trimEnd") return seq_s_trim(self,m)
    if (m=="at") return seq_s_at(self,argc,base)
    if (m=="codePointAt") return seq_s_codepointat(self,argc,base)
    if (m=="lastIndexOf") return seq_s_lastindexof(self,argc,base)
    if (m=="padStart" || m=="padEnd") return seq_s_pad(self,argc,base,m=="padStart")
    if (m=="repeat") return seq_s_repeat(self,argc,base)
    if (m=="substr") return seq_s_substr(self,argc,base)
    if (m=="normalize") return seq_s_normalize(self,argc,base)
    if (m=="localeCompare") return seq_s_localecompare(self,argc,base)
    if (m=="isWellFormed") return seq_s_wellformed(self,0)
    if (m=="toWellFormed") return seq_s_wellformed(self,1)
    if (m=="iterator") return seq_s_iter(self)
    if (m=="fromCharCode") return seq_s_fromcharcode(argc,base)
    if (m=="fromCodePoint") return seq_s_fromcodepoint(argc,base)
    if (m=="raw") return seq_s_raw(argc,base)
    if (m=="anchor") return seq_s_html(self,"a","name",arg(base,argc,1),1)
    if (m=="big") return seq_s_html(self,"big","","",0)
    if (m=="blink") return seq_s_html(self,"blink","","",0)
    if (m=="bold") return seq_s_html(self,"b","","",0)
    if (m=="fixed") return seq_s_html(self,"tt","","",0)
    if (m=="fontcolor") return seq_s_html(self,"font","color",arg(base,argc,1),1)
    if (m=="fontsize") return seq_s_html(self,"font","size",arg(base,argc,1),1)
    if (m=="italics") return seq_s_html(self,"i","","",0)
    if (m=="link") return seq_s_html(self,"a","href",arg(base,argc,1),1)
    if (m=="small") return seq_s_html(self,"small","","",0)
    if (m=="strike") return seq_s_html(self,"strike","","",0)
    if (m=="sub") return seq_s_html(self,"sub","","",0)
    if (m=="sup") return seq_s_html(self,"sup","","",0)
    return 0
}

# ---------------------------------------------------------------------------
# Shared helpers
# ---------------------------------------------------------------------------
# Integer-valued key string for index i (0 <= i < 2^53).
function seq_k(i,   k) {
    k=SeqKey[i]
    if (!k) { k=str(sprintf("%.0f",i+0)); SeqKey[i]=k }
    return k
}

# ToIntegerOrInfinity; infinities are clamped to +-1e300.  Callers test EX.
function seq_int(v,   n,x) {
    n=tonum(v)
    if (EX || FAULT) return 0
    if (same(n,NAN) || same(n,NZERO)) return 0
    if (same(n,PINF)) return 1e300
    if (same(n,NINF)) return -1e300
    x=N[n]
    x=x<0 ? -int(-x) : int(x)
    return x==0 ? 0 : x
}

# Sign of a comparator result (NaN counts as 0).
function seq_sign(n,   x) {
    if (same(n,NAN) || same(n,NZERO)) return 0
    if (same(n,PINF)) return 1
    if (same(n,NINF)) return -1
    x=N[n]
    return x<0 ? -1 : (x>0 ? 1 : 0)
}

# ToLength(Get(o,"length"))
function seq_len(o,   n) {
    n=seq_int(get(o,SeqKLength))
    if (n<0) return 0
    return n>SeqMax ? SeqMax : n
}

# Relative index clamped to [0,len] (for start/end style arguments).
function seq_rel(v,len,   r) {
    r=seq_int(v)
    if (r<0) { r+=len; return r<0 ? 0 : r }
    return r>len ? len : r
}

function seq_min(a,b) { return a<b ? a : b }
function seq_max(a,b) { return a>b ? a : b }

function seq_cdp(o,k,v) {
    if (define(o,k,v,"wec") || EX || FAULT) return
    fail("TypeError","cannot define property")
}

function seq_arraycreate(len,   o) {
    if (len>4294967295) return fail("RangeError","invalid array length")
    o=array()
    if (len>0) put(o,SeqKLength,num(len),1)
    return o
}

function seq_iterres(v,done,   o) {
    o=obj(I[R,"Object.prototype"],"Object")
    define(o,SeqKValue,v,"wec"); define(o,SeqKDone,bool(done),"wec")
    return o
}

# IteratorClose for a throw completion: errors from `return` are suppressed.
function seq_iterclose(it,   ex,m) {
    ex=EX; EX=0
    m=get(it,SeqKReturn)
    if (!EX && m!=U && m!=NIL && callable(m)) invoke(m,it,0)
    EX=ex
}

# ArraySpeciesCreate
function seq_species(orig,len,   c,r) {
    if (!isarray(orig)) return EX ? U : seq_arraycreate(len)
    c=get(orig,SeqKConstructor)
    if (EX || FAULT) return U
    if (isctor(c) && FnRealm[c]!=R && c==I[FnRealm[c],"Array"]) c=U
    if (isobj(c)) {
        c=get(c,W["species"])
        if (EX || FAULT) return U
        if (c==NIL) c=U
    }
    if (c==U) return seq_arraycreate(len)
    if (!isctor(c)) return fail("TypeError","species is not a constructor")
    return vm_construct(c,c,1,num(len))
}

function seq_callback(f) {
    if (callable(f)) return 1
    fail("TypeError","callback is not a function")
    return 0
}

# ---------------------------------------------------------------------------
# Array constructor and statics
# ---------------------------------------------------------------------------
function seq_array_ctor(argc,base,nt,   o,v,x,i) {
    o=array()
    if (nt) Proto[o]=ordinary_proto(nt,"Array.prototype")
    if (argc==1) {
        v=arg(base,argc,1)
        if (T[v]=="number") {
            if (same(v,NAN) || same(v,PINF) || same(v,NINF)) return fail("RangeError","invalid array length")
            x=same(v,NZERO) ? 0 : N[v]
            if (x<0 || x>4294967295 || x!=int(x)) return fail("RangeError","invalid array length")
            put(o,SeqKLength,v,1)
        } else {
            append(o,v)
        }
        return o
    }
    for (i=1;i<=argc;i++) append(o,S[base+i])
    return o
}

function seq_a_of(self,argc,base,   o,i) {
    if (isctor(self)) o=vm_construct(self,self,1,num(argc))
    else o=seq_arraycreate(argc)
    if (EX || FAULT) return U
    for (i=0;i<argc;i++) {
        seq_cdp(o,seq_k(i),S[base+i+1])
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(argc),1)
    return o
}

function seq_a_from(self,argc,base,   items,mapfn,thisarg,mapping,m,o,it,nx,k,res,v,mv,len,al) {
    items=arg(base,argc,1); mapfn=arg(base,argc,2); thisarg=arg(base,argc,3)
    mapping=(mapfn!=U)
    if (mapping && !callable(mapfn)) return fail("TypeError","mapper is not a function")
    m=U
    if (items!=U && items!=NIL) {
        m=get(items,W["iterator"])
        if (EX || FAULT) return U
        if (m==NIL) m=U
        if (m!=U && !callable(m)) return fail("TypeError","@@iterator is not a function")
    }
    if (m!=U) {
        o=isctor(self) ? vm_construct(self,self,0) : array()
        if (EX || FAULT) return U
        it=invoke(m,items,0)
        if (EX || FAULT) return U
        if (!isobj(it)) return fail("TypeError","iterator is not an object")
        nx=get(it,SeqKNext)
        if (EX || FAULT) return U
        for (k=0;;k++) {
            if (k>=SeqMax) { fail("TypeError","too many elements"); seq_iterclose(it); return U }
            res=invoke(nx,it,0)
            if (EX || FAULT) return U
            if (!isobj(res)) return fail("TypeError","iterator result is not an object")
            v=truth(get(res,SeqKDone))
            if (EX || FAULT) return U
            if (v) {
                put(o,SeqKLength,num(k),1)
                return (EX || FAULT) ? U : o
            }
            v=get(res,SeqKValue)
            if (EX || FAULT) return U
            if (mapping) {
                v=invoke(mapfn,thisarg,2,v,num(k))
                if (EX || FAULT) { seq_iterclose(it); return U }
            }
            seq_cdp(o,seq_k(k),v)
            if (EX || FAULT) { seq_iterclose(it); return U }
        }
    }
    al=box(items)
    if (EX || FAULT) return U
    len=seq_len(al)
    if (EX || FAULT) return U
    o=isctor(self) ? vm_construct(self,self,1,num(len)) : seq_arraycreate(len)
    if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(al,seq_k(k))
        if (EX || FAULT) return U
        if (mapping) {
            v=invoke(mapfn,thisarg,2,v,num(k))
            if (EX || FAULT) return U
        }
        seq_cdp(o,seq_k(k),v)
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len),1)
    return (EX || FAULT) ? U : o
}

# ---------------------------------------------------------------------------
# Array.fromAsync
#
# The algorithm is an async function over for-await, so it is compiled once per
# realm (on first use) from a fixed source text.  Every abstract operation it needs
# reaches it through the private helper object `h` whose natives are the "Array.fa*"
# builtins below; nothing the script can observe is looked up on user-visible objects.
# ---------------------------------------------------------------------------
function seq_fa_source(   r) {
    r=r "(function (h) { 'use strict'; return async function (C, asyncItems, mapfn, thisArg) {"
    r=r " var mapping = mapfn !== undefined;"
    r=r " if (mapping && !h.faCallable(mapfn)) h.faTypeError('Array.fromAsync: mapper is not callable');"
    r=r " var usingAsync = h.faMethod(asyncItems, h.asyncIterator);"
    r=r " var usingSync;"
    r=r " if (usingAsync === undefined) usingSync = h.faMethod(asyncItems, h.iterator);"
    r=r " var A, k = 0, len;"
    r=r " if (usingAsync !== undefined || usingSync !== undefined) {"
    r=r "  var isAsync = usingAsync !== undefined;"
    r=r "  var it = h.faCall0(isAsync ? usingAsync : usingSync, asyncItems);"
    r=r "  if (!h.faIsObject(it)) h.faTypeError('Array.fromAsync: iterator is not an object');"
    r=r "  A = h.faIsCtor(C) ? h.faConstruct(C) : h.faArray(0);"
    r=r "  var src = { [isAsync ? h.asyncIterator : h.iterator]: function () { return it; } };"
    r=r "  for await (var v of src) {"
    r=r "   if (k >= 9007199254740991) h.faTypeError('Array.fromAsync: too many elements');"
    r=r "   var mv = v;"
    r=r "   if (mapping) mv = await h.faCall2(mapfn, thisArg, v, k);"
    r=r "   h.faCdp(A, k, mv);"
    r=r "   k++;"
    r=r "  }"
    r=r "  h.faSetLen(A, k);"
    r=r "  return A;"
    r=r " }"
    r=r " var arrayLike = h.faToObject(asyncItems);"
    r=r " len = h.faLen(arrayLike);"
    r=r " A = h.faIsCtor(C) ? h.faConstruct(C, len) : h.faArray(len);"
    r=r " for (k = 0; k < len; k++) {"
    r=r "  var kv = await h.faGet(arrayLike, k);"
    r=r "  if (mapping) kv = await h.faCall2(mapfn, thisArg, kv, k);"
    r=r "  h.faCdp(A, k, kv);"
    r=r " }"
    r=r " h.faSetLen(A, len);"
    r=r " return A;"
    r=r "}; })"
    return r
}

function seq_fa_def(h,name,arity) {
    define(h,str(name),native("Array." name,name,arity),"wec")
}

function seq_a_fromasync(self,argc,base,   h,fn,impl,i,n,names) {
    impl=I[R,"Array.fromAsyncImpl"]
    if (!impl) {
        h=obj(NIL,"Object")
        n=split("faIsCtor:1 faCallable:1 faIsObject:1 faMethod:2 faCall0:2 faCall2:4 faConstruct:2 faArray:1 faCdp:3 faSetLen:2 faToObject:1 faLen:1 faGet:2 faTypeError:1",names," ")
        for (i=1;i<=n;i++) seq_fa_def(h,substr(names[i],1,index(names[i],":")-1),substr(names[i],index(names[i],":")+1)+0)
        define(h,str("asyncIterator"),W["asyncIterator"],"wec")
        define(h,str("iterator"),W["iterator"],"wec")
        fn=eval_script(str(seq_fa_source()))
        if (EX || FAULT) return U
        impl=invoke(fn,U,1,h)
        if (EX || FAULT) return U
        I[R,"Array.fromAsyncImpl"]=impl
    }
    return invoke(impl,U,4,self,arg(base,argc,1),arg(base,argc,2),arg(base,argc,3))
}

function seq_fa_call(m,argc,base,   a,b,c,d,v) {
    a=arg(base,argc,1); b=arg(base,argc,2); c=arg(base,argc,3); d=arg(base,argc,4)
    if (m=="faIsCtor") return bool(isctor(a))
    if (m=="faCallable") return bool(callable(a))
    if (m=="faIsObject") return bool(isobj(a))
    if (m=="faMethod") {
        v=get(a,b)
        if (EX || FAULT) return U
        if (v==NIL) return U
        if (v!=U && !callable(v)) return fail("TypeError","method is not callable")
        return v
    }
    if (m=="faCall0") return invoke(a,b,0)
    if (m=="faCall2") return invoke(a,b,2,c,d)
    if (m=="faConstruct") return argc>1 ? vm_construct(a,a,1,b) : vm_construct(a,a,0)
    if (m=="faArray") { v=seq_int(a); return (EX || FAULT) ? U : seq_arraycreate(v) }
    if (m=="faCdp") { seq_cdp(a,tokey(b),c); return U }
    if (m=="faSetLen") { put(a,SeqKLength,b,1); return U }
    if (m=="faToObject") return box(a)
    if (m=="faLen") { v=seq_len(a); return (EX || FAULT) ? U : num(v) }
    if (m=="faGet") return get(a,tokey(b))
    if (m=="faTypeError") return fail("TypeError",text(tostr(a)))
    return 0
}

# ---------------------------------------------------------------------------
# Array.prototype
# ---------------------------------------------------------------------------
function seq_a_at(self,argc,base,   o,len,k) {
    o=box(self); if (EX) return U
    len=seq_len(o); k=seq_int(arg(base,argc,1))
    if (EX || FAULT) return U
    if (k<0) k+=len
    if (k<0 || k>=len) return U
    return get(o,seq_k(k))
}

function seq_concatspreadable(e,   s) {
    if (!isobj(e)) return 0
    s=get(e,W["isConcatSpreadable"])
    if (EX || FAULT) return 0
    if (s!=U) return truth(s)
    return isarray(e)
}

function seq_a_concat(self,argc,base,   o,r,n,i,e,len,k,pk,sp) {
    o=box(self); if (EX) return U
    r=seq_species(o,0); if (EX || FAULT) return U
    n=0
    for (i=0;i<=argc;i++) {
        e=(i==0 ? o : S[base+i])
        sp=seq_concatspreadable(e)
        if (EX || FAULT) return U
        if (sp) {
            len=seq_len(e); if (EX || FAULT) return U
            if (n+len>SeqMax) return fail("TypeError","array too long")
            for (k=0;k<len;k++) {
                pk=seq_k(k)
                if (has(e,pk)) {
                    seq_cdp(r,seq_k(n),get(e,pk))
                    if (EX || FAULT) return U
                } else if (EX || FAULT) return U
                n++
            }
        } else {
            if (n>=SeqMax) return fail("TypeError","array too long")
            seq_cdp(r,seq_k(n),e)
            if (EX || FAULT) return U
            n++
        }
    }
    put(r,SeqKLength,num(n),1)
    return (EX || FAULT) ? U : r
}

function seq_a_copywithin(self,argc,base,   o,len,to,from,final,count,dir,fk,tk) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    to=seq_rel(arg(base,argc,1),len); from=seq_rel(arg(base,argc,2),len)
    final=(arg(base,argc,3)==U) ? len : seq_rel(arg(base,argc,3),len)
    if (EX || FAULT) return U
    count=seq_min(final-from,len-to)
    dir=1
    if (from<to && to<from+count) { dir=-1; from+=count-1; to+=count-1 }
    while (count>0) {
        fk=seq_k(from); tk=seq_k(to)
        if (has(o,fk)) put(o,tk,get(o,fk),1)
        else if (!EX && !FAULT) remove(o,tk,1)
        if (EX || FAULT) return U
        from+=dir; to+=dir; count--
    }
    return o
}

function seq_a_fill(self,argc,base,   o,len,k,final) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    k=seq_rel(arg(base,argc,2),len)
    final=(arg(base,argc,3)==U) ? len : seq_rel(arg(base,argc,3),len)
    if (EX || FAULT) return U
    for (;k<final;k++) {
        put(o,seq_k(k),arg(base,argc,1),1)
        if (EX || FAULT) return U
    }
    return o
}

# every / some / forEach
function seq_a_each(self,argc,base,m,   o,len,f,t,k,pk,v,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            r=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            if (m=="every" && !truth(r)) return FALSE
            if (m=="some" && truth(r)) return TRUE
        } else if (EX || FAULT) return U
    }
    if (m=="every") return TRUE
    if (m=="some") return FALSE
    return U
}

function seq_a_map(self,argc,base,   o,len,f,t,r,k,pk,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    r=seq_species(o,len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            v=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            seq_cdp(r,pk,v)
        }
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_filter(self,argc,base,   o,len,f,t,r,k,pk,v,sel,to) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    r=seq_species(o,0); if (EX || FAULT) return U
    to=0
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            sel=invoke(f,t,3,v,num(k),o)
            if (EX || FAULT) return U
            if (truth(sel)) {
                seq_cdp(r,seq_k(to),v); to++
            }
        }
        if (EX || FAULT) return U
    }
    return r
}

# find / findIndex / findLast / findLastIndex (holes are visited as undefined)
function seq_a_find(self,argc,base,m,   o,len,f,t,k,v,r,rev,idx) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1); t=arg(base,argc,2)
    if (!seq_callback(f)) return U
    rev=(m=="findLast" || m=="findLastIndex"); idx=(m ~ /Index$/)
    for (k=(rev?len-1:0); rev?k>=0:k<len; k+=(rev?-1:1)) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        r=invoke(f,t,3,v,num(k),o)
        if (EX || FAULT) return U
        if (truth(r)) return idx ? num(k) : v
    }
    return idx ? num(-1) : U
}

# FlattenIntoArray; returns the new target index or -1 on abrupt completion.
function seq_flatten(target,src,srclen,start,depth,mapper,t,   ti,k,pk,v,len,isarr) {
    ti=start
    for (k=0;k<srclen;k++) {
        pk=seq_k(k)
        if (has(src,pk)) {
            v=get(src,pk)
            if (EX || FAULT) return -1
            if (mapper) {
                v=invoke(mapper,t,3,v,num(k),src)
                if (EX || FAULT) return -1
            }
            isarr=0
            if (depth>0) { isarr=isarray(v); if (EX || FAULT) return -1 }
            if (isarr) {
                len=seq_len(v); if (EX || FAULT) return -1
                ti=seq_flatten(target,v,len,ti,depth-1,0,U)
                if (ti<0) return -1
            } else {
                if (ti>=SeqMax) { fail("TypeError","array too long"); return -1 }
                seq_cdp(target,seq_k(ti),v)
                if (EX || FAULT) return -1
                ti++
            }
        } else if (EX || FAULT) return -1
    }
    return ti
}

function seq_a_flat(self,argc,base,mapped,   o,len,f,t,depth,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=0; t=U; depth=1
    if (mapped) {
        f=arg(base,argc,1); t=arg(base,argc,2)
        if (!seq_callback(f)) return U
    } else if (arg(base,argc,1)!=U) {
        depth=seq_int(arg(base,argc,1))
        if (EX || FAULT) return U
        if (depth<0) depth=0
    }
    r=seq_species(o,0); if (EX || FAULT) return U
    seq_flatten(r,o,len,0,depth,f,t)
    return (EX || FAULT) ? U : r
}

function seq_svz(a,b) { return equal(a,b) || (same(a,NAN) && same(b,NAN)) }

function seq_a_includes(self,argc,base,   o,len,n,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return FALSE
    n=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    if (n>=len) return FALSE
    k=n>=0 ? n : seq_max(len+n,0)
    for (;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (seq_svz(v,arg(base,argc,1))) return TRUE
    }
    return FALSE
}

function seq_a_indexof(self,argc,base,   o,len,n,k,pk,v,x) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return num(-1)
    n=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    if (n>=len) return num(-1)
    k=n>=0 ? n : seq_max(len+n,0)
    x=arg(base,argc,1)
    for (;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (equal(v,x)) return num(k)
        } else if (EX || FAULT) return U
    }
    return num(-1)
}

function seq_a_lastindexof(self,argc,base,   o,len,n,k,pk,v,x) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) return num(-1)
    n=argc>1 ? seq_int(S[base+2]) : len-1
    if (EX || FAULT) return U
    k=n>=0 ? seq_min(n,len-1) : len+n
    x=arg(base,argc,1)
    for (;k>=0;k--) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (equal(v,x)) return num(k)
        } else if (EX || FAULT) return U
    }
    return num(-1)
}

function seq_a_join(self,argc,base,   o,len,sep,h,k,v,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    sep=arg(base,argc,1)
    sep=(sep==U) ? "002c" : str_hex(tostr(sep))
    if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v!=U && v!=NIL) {
            v=tostr(v)
            if (EX || FAULT) return U
            h=str_hex(v)
        } else h=""
        r=(k>0) ? r sep h : h
    }
    return str16(r)
}

function seq_a_tostring(self,   o,j) {
    o=box(self); if (EX) return U
    j=get(o,SeqKJoin)
    if (EX || FAULT) return U
    if (!callable(j)) j=SeqObjToString[R]!="" && callable(SeqObjToString[R]) ? SeqObjToString[R] : get(I[R,"Object.prototype"],str("toString"))
    return invoke(j,o,0)
}

function seq_a_tolocale(self,   o,len,k,v,f,r) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v!=U && v!=NIL) {
            f=get(v,SeqKToLocale)
            if (EX || FAULT) return U
            if (!callable(f)) return fail("TypeError","toLocaleString is not a function")
            v=tostr(invoke(f,v,0))
            if (EX || FAULT) return U
            r=r (k>0 ? "002c" : "") str_hex(v)
        } else if (k>0) r=r "002c"
    }
    return str16(r)
}

function seq_a_pop(self,   o,len,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) { put(o,SeqKLength,num(0),1); return U }
    k=seq_k(len-1)
    v=get(o,k)
    if (EX || FAULT) return U
    remove(o,k,1)
    if (EX || FAULT) return U
    put(o,SeqKLength,num(len-1),1)
    return (EX || FAULT) ? U : v
}

function seq_a_push(self,argc,base,   o,len,i) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len+argc>SeqMax) return fail("TypeError","array too long")
    for (i=1;i<=argc;i++) {
        put(o,seq_k(len),S[base+i],1); len++
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len),1)
    return (EX || FAULT) ? U : num(len)
}

function seq_a_shift(self,   o,len,first,k,from,to) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len==0) { put(o,SeqKLength,num(0),1); return U }
    first=get(o,SeqKZero)
    if (EX || FAULT) return U
    for (k=1;k<len;k++) {
        from=seq_k(k); to=seq_k(k-1)
        if (has(o,from)) put(o,to,get(o,from),1)
        else if (!EX && !FAULT) remove(o,to,1)
        if (EX || FAULT) return U
    }
    remove(o,seq_k(len-1),1)
    if (EX || FAULT) return U
    put(o,SeqKLength,num(len-1),1)
    return (EX || FAULT) ? U : first
}

function seq_a_unshift(self,argc,base,   o,len,k,from,to,j,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (argc>0) {
        if (len+argc>SeqMax) return fail("TypeError","array too long")
        for (k=len;k>0;k--) {
            from=seq_k(k-1); to=seq_k(k+argc-1)
            if (has(o,from)) {
                v=get(o,from)
                if (!EX && !FAULT) put(o,to,v,1)
            } else if (!EX && !FAULT) remove(o,to,1)
            if (EX || FAULT) return U
        }
        for (j=1;j<=argc;j++) {
            put(o,seq_k(j-1),S[base+j],1)
            if (EX || FAULT) return U
        }
    }
    put(o,SeqKLength,num(len+argc),1)
    return (EX || FAULT) ? U : num(len+argc)
}

function seq_a_reverse(self,   o,len,mid,lo,hi,lk,hk,lex,hex_,lv,hv) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    mid=int(len/2)
    for (lo=0;lo!=mid;lo++) {
        hi=len-lo-1; lk=seq_k(lo); hk=seq_k(hi)
        lex=has(o,lk); if (EX || FAULT) return U
        if (lex) { lv=get(o,lk); if (EX || FAULT) return U }
        hex_=has(o,hk); if (EX || FAULT) return U
        if (hex_) { hv=get(o,hk); if (EX || FAULT) return U }
        if (lex && hex_) { put(o,lk,hv,1); if (!EX && !FAULT) put(o,hk,lv,1) }
        else if (!lex && hex_) { put(o,lk,hv,1); if (!EX && !FAULT) remove(o,hk,1) }
        else if (lex && !hex_) { remove(o,lk,1); if (!EX && !FAULT) put(o,hk,lv,1) }
        if (EX || FAULT) return U
    }
    return o
}

function seq_a_slice(self,argc,base,   o,len,k,final,count,r,n,pk) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    k=seq_rel(arg(base,argc,1),len)
    final=(arg(base,argc,2)==U) ? len : seq_rel(arg(base,argc,2),len)
    if (EX || FAULT) return U
    count=seq_max(final-k,0)
    r=seq_species(o,count); if (EX || FAULT) return U
    n=0
    for (;k<final;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            seq_cdp(r,seq_k(n),get(o,pk))
        }
        if (EX || FAULT) return U
        n++
    }
    put(r,SeqKLength,num(n),1)
    return (EX || FAULT) ? U : r
}

function seq_a_splice(self,argc,base,   o,len,start,ins,del,dc,r,k,from,to,fk,tk,i) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    start=seq_rel(arg(base,argc,1),len)
    if (EX || FAULT) return U
    if (argc==0) { ins=0; del=0 }
    else if (argc==1) { ins=0; del=len-start }
    else {
        ins=argc-2
        dc=seq_int(S[base+2]); if (EX || FAULT) return U
        del=seq_min(seq_max(dc,0),len-start)
    }
    if (len+ins-del>SeqMax) return fail("TypeError","array too long")
    r=seq_species(o,del); if (EX || FAULT) return U
    for (k=0;k<del;k++) {
        from=seq_k(start+k)
        if (has(o,from)) seq_cdp(r,seq_k(k),get(o,from))
        if (EX || FAULT) return U
    }
    put(r,SeqKLength,num(del),1)
    if (EX || FAULT) return U
    if (ins<del) {
        for (k=start;k<len-del;k++) {
            fk=seq_k(k+del); tk=seq_k(k+ins)
            if (has(o,fk)) put(o,tk,get(o,fk),1)
            else if (!EX && !FAULT) remove(o,tk,1)
            if (EX || FAULT) return U
        }
        for (k=len;k>len-del+ins;k--) {
            remove(o,seq_k(k-1),1)
            if (EX || FAULT) return U
        }
    } else if (ins>del) {
        for (k=len-del;k>start;k--) {
            fk=seq_k(k+del-1); tk=seq_k(k+ins-1)
            if (has(o,fk)) put(o,tk,get(o,fk),1)
            else if (!EX && !FAULT) remove(o,tk,1)
            if (EX || FAULT) return U
        }
    }
    for (i=0;i<ins;i++) {
        put(o,seq_k(start+i),S[base+3+i],1)
        if (EX || FAULT) return U
    }
    put(o,SeqKLength,num(len-del+ins),1)
    return (EX || FAULT) ? U : r
}

function seq_a_reduce(self,argc,base,right,   o,len,f,k,acc,have,pk,v,step,end) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    f=arg(base,argc,1)
    if (!seq_callback(f)) return U
    k=right ? len-1 : 0; step=right ? -1 : 1; end=right ? -1 : len
    have=(argc>=2)
    if (have) acc=S[base+2]
    else {
        for (;k!=end && !have;k+=step) {
            pk=seq_k(k)
            if (has(o,pk)) { acc=get(o,pk); have=1 }
            if (EX || FAULT) return U
        }
        if (!have) return fail("TypeError","reduce of empty array with no initial value")
    }
    for (;k!=end;k+=step) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            acc=invoke(f,U,4,acc,v,num(k),o)
        }
        if (EX || FAULT) return U
    }
    return acc
}

# Stable merge sort of the permutation idx[1..n]; ordering by cmp function (or
# by UTF-16 code unit order of strs[] when cmp is 0).  Sets EX on abrupt exit.
function seq_msort(n,idx,vals,strs,cmp,   tmp,w,lo,mid,hi,i,j,k,r,x,y) {
    for (w=1;w<n;w*=2) {
        for (lo=1;lo<=n;lo+=2*w) {
            mid=lo+w-1
            if (mid>=n) break
            hi=seq_min(lo+2*w-1,n)
            i=lo; j=mid+1; k=lo
            while (i<=mid && j<=hi) {
                x=idx[i]; y=idx[j]
                if (cmp) {
                    r=invoke(cmp,U,2,vals[x],vals[y])
                    if (EX || FAULT) return
                    r=tonum(r)
                    if (EX || FAULT) return
                    r=(seq_sign(r)<=0)
                } else r=((strs[x] "")<=(strs[y] ""))
                if (r) tmp[k++]=idx[i++]
                else tmp[k++]=idx[j++]
            }
            while (i<=mid) tmp[k++]=idx[i++]
            while (j<=hi) tmp[k++]=idx[j++]
            for (k=lo;k<=hi;k++) idx[k]=tmp[k]
        }
    }
}

# Sort vals[1..n] (no undefined entries) into sorted[1..n].
function seq_sortvals(n,vals,sorted,cmp,   idx,strs,i,v) {
    for (i=1;i<=n;i++) {
        idx[i]=i
        if (!cmp) {
            strs[i]=str_hex(tostr(vals[i]))
            if (EX || FAULT) return
        }
    }
    seq_msort(n,idx,vals,strs,cmp)
    if (EX || FAULT) return
    for (i=1;i<=n;i++) sorted[i]=vals[idx[i]]
}

function seq_a_sort(self,argc,base,   cmp,o,len,k,pk,v,n,vals,sorted,undef,i,j) {
    cmp=arg(base,argc,1)
    if (cmp!=U && !callable(cmp)) return fail("TypeError","comparator must be a function")
    if (cmp==U) cmp=0
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    if (len<2) return o
    n=0; undef=0
    for (k=0;k<len;k++) {
        pk=seq_k(k)
        if (has(o,pk)) {
            v=get(o,pk)
            if (EX || FAULT) return U
            if (v==U) undef++
            else vals[++n]=v
        } else if (EX || FAULT) return U
    }
    seq_sortvals(n,vals,sorted,cmp)
    if (EX || FAULT) return U
    j=0
    for (i=1;i<=n;i++) {
        put(o,seq_k(j),sorted[i],1); j++
        if (EX || FAULT) return U
    }
    for (i=0;i<undef;i++) {
        put(o,seq_k(j),U,1); j++
        if (EX || FAULT) return U
    }
    for (;j<len;j++) {
        remove(o,seq_k(j),1)
        if (EX || FAULT) return U
    }
    return o
}

function seq_a_tosorted(self,argc,base,   cmp,o,len,k,v,n,vals,sorted,undef,r,i,j) {
    cmp=arg(base,argc,1)
    if (cmp!=U && !callable(cmp)) return fail("TypeError","comparator must be a function")
    if (cmp==U) cmp=0
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    r=seq_arraycreate(len); if (EX || FAULT) return U
    n=0; undef=0
    for (k=0;k<len;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        if (v==U) undef++
        else vals[++n]=v
    }
    seq_sortvals(n,vals,sorted,cmp)
    if (EX || FAULT) return U
    j=0
    for (i=1;i<=n;i++) { seq_cdp(r,seq_k(j),sorted[i]); j++; if (EX || FAULT) return U }
    for (i=0;i<undef;i++) { seq_cdp(r,seq_k(j),U); j++; if (EX || FAULT) return U }
    return r
}

function seq_a_toreversed(self,   o,len,r,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    r=seq_arraycreate(len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        v=get(o,seq_k(len-k-1))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(k),v)
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_tospliced(self,argc,base,   o,len,start,ins,skip,dc,newlen,r,i,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o); if (EX || FAULT) return U
    start=seq_rel(arg(base,argc,1),len)
    if (EX || FAULT) return U
    if (argc==0) { ins=0; skip=0 }
    else if (argc==1) { ins=0; skip=len-start }
    else {
        ins=argc-2
        dc=seq_int(S[base+2]); if (EX || FAULT) return U
        skip=seq_min(seq_max(dc,0),len-start)
    }
    newlen=len+ins-skip
    if (newlen>SeqMax) return fail("TypeError","array too long")
    r=seq_arraycreate(newlen); if (EX || FAULT) return U
    i=0
    for (;i<start;i++) {
        v=get(o,seq_k(i))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(i),v)
        if (EX || FAULT) return U
    }
    for (k=0;k<ins;k++) {
        seq_cdp(r,seq_k(i),S[base+3+k]); i++
        if (EX || FAULT) return U
    }
    for (k=start+skip;i<newlen;k++) {
        v=get(o,seq_k(k))
        if (EX || FAULT) return U
        seq_cdp(r,seq_k(i),v); i++
        if (EX || FAULT) return U
    }
    return r
}

function seq_a_with(self,argc,base,   o,len,rel,act,r,k,v) {
    o=box(self); if (EX) return U
    len=seq_len(o)
    rel=seq_int(arg(base,argc,1))
    if (EX || FAULT) return U
    act=rel>=0 ? rel : len+rel
    if (act>=len || act<0) return fail("RangeError","index out of range")
    r=seq_arraycreate(len); if (EX || FAULT) return U
    for (k=0;k<len;k++) {
        if (k==act) v=arg(base,argc,2)
        else { v=get(o,seq_k(k)); if (EX || FAULT) return U }
        seq_cdp(r,seq_k(k),v)
        if (EX || FAULT) return U
    }
    return r
}

# ---------------------------------------------------------------------------
# Array iterators
# ---------------------------------------------------------------------------
function seq_a_iter(self,m,   o) {
    o=box(self); if (EX) return U
    return array_iterator(o,m)
}

function array_iterator(o,m,   it) {
    it=obj(I[R,"ArrayIteratorPrototype"],"Array Iterator")
    SeqIT[it]=o; SeqII[it]=0; SeqIK[it]=m
    return it
}

function seq_ai_next(self,   o,i,len,m,v,pair) {
    if (!isobj(self) || Kind[self]!="Array Iterator") return fail("TypeError","incompatible receiver")
    o=SeqIT[self]
    if (o=="") return seq_iterres(U,1)
    i=SeqII[self]; m=SeqIK[self]
    if (ta_is(o)) {
        if (ta_oob(o)) return fail("TypeError","typed array is detached or out of bounds")
        len=ta_length(o)
    } else {
        len=seq_len(o)
        if (EX || FAULT) return U
    }
    if (i>=len) { SeqIT[self]=""; return seq_iterres(U,1) }
    SeqII[self]=i+1
    if (m=="keys") return seq_iterres(num(i),0)
    v=get(o,seq_k(i))
    if (EX || FAULT) return U
    if (m=="values") return seq_iterres(v,0)
    pair=array(); append(pair,num(i)); append(pair,v)
    return seq_iterres(pair,0)
}

# ---------------------------------------------------------------------------
# String helpers
# ---------------------------------------------------------------------------
# Value of the code unit at zero-based index i of hex string h.
function seq_u(h,i,   x) {
    x=substr(h,4*i+1,4)
    if (!(x in SeqUnit)) SeqUnit[x]=hexnum(x)
    return SeqUnit[x]
}

# Code point at index i (< n); the unit count consumed is left in SeqCPN.
function seq_cpat(h,i,n,   u,v) {
    u=seq_u(h,i); SeqCPN=1
    if (u>=55296 && u<56320 && i+1<n) {
        v=seq_u(h,i+1)
        if (v>=56320 && v<57344) { SeqCPN=2; return (u-55296)*1024+(v-56320)+65536 }
    }
    return u
}

function seq_cpenc(cp) {
    if (cp<65536) return sprintf("%04x",cp)
    cp-=65536
    return sprintf("%04x%04x",55296+int(cp/1024),56320+cp%1024)
}

# RequireObjectCoercible(this) then ToString; returns the string id or U with EX.
function seq_this(self) {
    if (self==U || self==NIL) return fail("TypeError","String.prototype method called on null or undefined")
    return tostr(self)
}

function seq_substr(id,from,to,   h) {
    if (from<=0 && to>=str_len(id)) return id
    if (to<=from) return str("")
    return str16(substr(str_hex(id),4*from+1,4*(to-from)))
}

function seq_isascii(h,   i,n) {
    n=length(h)
    for (i=1;i<=n;i+=4) if (substr(h,i,2)!="00" || substr(h,i+2,1)>"7") return 0
    return 1
}

function seq_isregexp(v,   m) {
    if (!isobj(v)) return 0
    m=get(v,W["match"])
    if (EX || FAULT) return 0
    if (m!=U) return truth(m)
    return Kind[v]=="RegExp"
}

# StringIndexOf: first unit index >= from where sh occurs in h, or -1.
function seq_find(h,sh,from,   n,sn,p,i,q) {
    n=length(h)/4; sn=length(sh)/4
    if (sn==0) return from<=n ? from : -1
    if (from+sn>n) return -1
    p=4*from
    for (;;) {
        i=index(substr(h,p+1),sh)
        if (i==0) return -1
        q=p+i-1
        if (q%4==0) return q/4
        p=q+1
    }
}

# ---------------------------------------------------------------------------
# String.prototype
# ---------------------------------------------------------------------------
function seq_s_charat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return str("")
    return seq_substr(s,p,p+1)
}

function seq_s_charcodeat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return NAN
    return num(seq_u(str_hex(s),p))
}

function seq_s_codepointat(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0 || p>=n) return U
    return num(seq_cpat(str_hex(s),p,n))
}

function seq_s_at(self,argc,base,   s,p,n) {
    s=seq_this(self); if (EX) return U
    p=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (p<0) p+=n
    if (p<0 || p>=n) return U
    return seq_substr(s,p,p+1)
}

function seq_s_concat(self,argc,base,   s,r,i,v) {
    s=seq_this(self); if (EX) return U
    r=H[s]
    for (i=1;i<=argc;i++) {
        v=tostr(S[base+i])
        if (EX || FAULT) return U
        r=r str_hex(v)
    }
    return str16(r)
}

function seq_s_indexof(self,argc,base,   s,x,p,n) {
    s=seq_this(self); if (EX) return U
    x=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    p=seq_int(arg(base,argc,2)); if (EX || FAULT) return U
    n=str_len(s)
    p=seq_min(seq_max(p,0),n)
    return num(seq_find(str_hex(s),str_hex(x),p))
}

function seq_s_lastindexof(self,argc,base,   s,x,v,p,n,sn,i,sh,h) {
    s=seq_this(self); if (EX) return U
    x=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    v=tonum(arg(base,argc,2)); if (EX || FAULT) return U
    h=str_hex(s); sh=str_hex(x)
    n=length(h)/4; sn=length(sh)/4
    if (same(v,NAN) || same(v,PINF)) p=n
    else { p=seq_int(v); p=seq_min(seq_max(p,0),n) }
    i=seq_min(p,n-sn)
    for (;i>=0;i--) if (substr(h,4*i+1,4*sn)==sh) return num(i)
    return num(-1)
}

function seq_s_contains(self,argc,base,m,   s,x,p,n,sn,e,st,h) {
    s=seq_this(self); if (EX) return U
    x=arg(base,argc,1)
    if (seq_isregexp(x)) return fail("TypeError","first argument must not be a regular expression")
    if (EX || FAULT) return U
    x=tostr(x); if (EX || FAULT) return U
    h=str_hex(s); n=length(h)/4; sn=str_len(x)
    if (m=="endsWith") {
        e=(arg(base,argc,2)==U) ? n : seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
        if (EX || FAULT) return U
        st=e-sn
        if (st<0) return FALSE
        return bool(substr(h,4*st+1,4*sn)==str_hex(x))
    }
    p=seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
    if (EX || FAULT) return U
    if (m=="includes") return bool(seq_find(h,str_hex(x),p)>=0)
    if (p+sn>n) return FALSE
    return bool(substr(h,4*p+1,4*sn)==str_hex(x))
}

function seq_s_slice(self,argc,base,   s,n,from,to) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    from=seq_rel(arg(base,argc,1),n)
    to=(arg(base,argc,2)==U) ? n : seq_rel(arg(base,argc,2),n)
    if (EX || FAULT) return U
    return seq_substr(s,from,to)
}

function seq_s_substring(self,argc,base,   s,n,a,b) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    a=seq_min(seq_max(seq_int(arg(base,argc,1)),0),n)
    if (EX || FAULT) return U
    b=(arg(base,argc,2)==U) ? n : seq_min(seq_max(seq_int(arg(base,argc,2)),0),n)
    if (EX || FAULT) return U
    return a<b ? seq_substr(s,a,b) : seq_substr(s,b,a)
}

function seq_s_substr(self,argc,base,   s,n,st,l,e) {
    s=seq_this(self); if (EX) return U
    n=str_len(s)
    st=seq_rel(arg(base,argc,1),n)
    if (EX || FAULT) return U
    l=(arg(base,argc,2)==U) ? n : seq_int(arg(base,argc,2))
    if (EX || FAULT) return U
    e=seq_min(st+seq_min(seq_max(l,0),n),n)
    if (st>=e) return str("")
    return seq_substr(s,st,e)
}

function seq_s_case(self,mode,   s,h,i,n,u,r,t) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s); n=length(h)
    if (seq_isascii(h)) {
        for (i=1;i<=n;i+=4) {
            u=substr(h,i,4)
            if (mode=="lower") r=r ((u in SeqLoTab) ? SeqLoTab[u] : u)
            else r=r ((u in SeqUpTab) ? SeqUpTab[u] : u)
        }
        return str16(r)
    }
    r=host_request(mode "\t" h)
    if (host_error!="") return fail("Error","host case mapping failed: " host_error)
    return str16(r)
}

function seq_s_normalize(self,argc,base,   s,f,h,r) {
    s=seq_this(self); if (EX) return U
    f=arg(base,argc,1)
    if (f==U) f="NFC"
    else {
        f=text(tostr(f)); if (EX || FAULT) return U
        if (f!="NFC" && f!="NFD" && f!="NFKC" && f!="NFKD") return fail("RangeError","invalid normalization form")
    }
    h=str_hex(s)
    if (seq_isascii(h)) return s
    r=host_request("normalize\t" f "\t" h)
    if (host_error!="") return fail("Error","host normalization failed: " host_error)
    return str16(r)
}

function seq_s_localecompare(self,argc,base,   s,t,r) {
    s=seq_this(self); if (EX) return U
    t=tostr(arg(base,argc,1)); if (EX || FAULT) return U
    if (s==t) return num(0)
    r=host_request("collate\t" str_hex(s) "\t" str_hex(t))
    if (host_error!="") return fail("Error","host collation failed: " host_error)
    return num(r+0)
}

function seq_s_trim(self,m,   s,h,a,b,n) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s); n=length(h)/4
    a=0; b=n
    if (m!="trimEnd") while (a<b && (substr(h,4*a+1,4) in SeqWS)) a++
    if (m!="trimStart") while (b>a && (substr(h,4*b-3,4) in SeqWS)) b--
    return seq_substr(s,a,b)
}

function seq_s_pad(self,argc,base,atstart,   s,max,f,n,fl,fh,pad,k) {
    s=seq_this(self); if (EX) return U
    max=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    n=str_len(s)
    if (max<=n) return s
    f=arg(base,argc,2)
    fh=(f==U) ? "0020" : str_hex(tostr(f))
    if (EX || FAULT) return U
    if (fh=="") return s
    fl=max-n
    if (fl>1073741824) return fail("RangeError","invalid string length")
    k=length(fh)/4
    pad=fh
    while (length(pad)/4<fl) pad=pad pad
    pad=substr(pad,1,4*fl)
    return str16(atstart ? pad str_hex(s) : str_hex(s) pad)
}

function seq_s_repeat(self,argc,base,   s,c,n,h,r,total) {
    s=seq_this(self); if (EX) return U
    c=seq_int(arg(base,argc,1)); if (EX || FAULT) return U
    if (c<0 || c>=1e300) return fail("RangeError","invalid count")
    h=str_hex(s)
    if (c==0 || h=="") return str("")
    if (c*length(h)/4>1073741824) return fail("RangeError","invalid string length")
    n=c; r=""
    while (n>0) {
        if (n%2==1) r=r h
        n=int(n/2)
        if (n>0) h=h h
    }
    return str16(r)
}

function seq_s_wellformed(self,fix,   s,h,n,i,u,v,r,ok) {
    s=seq_this(self); if (EX) return U
    h=str_hex(s)
    if (h !~ /d[89a-f][0-9a-f][0-9a-f]/) return fix ? s : TRUE
    n=length(h)/4; ok=1
    for (i=0;i<n;i++) {
        u=seq_u(h,i)
        if (u>=55296 && u<56320 && i+1<n && seq_u(h,i+1)>=56320 && seq_u(h,i+1)<57344) {
            r=r substr(h,4*i+1,8); i++
        } else if (u>=55296 && u<57344) {
            ok=0; r=r "fffd"
        } else r=r substr(h,4*i+1,4)
    }
    if (!fix) return bool(ok)
    return ok ? s : str16(r)
}

function seq_s_iter(self,   s,it) {
    s=seq_this(self); if (EX) return U
    it=obj(I[R,"StringIteratorPrototype"],"String Iterator")
    SeqST[it]=s; SeqSP[it]=0
    return it
}

function seq_si_next(self,   s,p,n,cp) {
    if (!isobj(self) || Kind[self]!="String Iterator") return fail("TypeError","incompatible receiver")
    s=SeqST[self]
    if (s=="") return seq_iterres(U,1)
    p=SeqSP[self]; n=str_len(s)
    if (p>=n) { SeqST[self]=""; return seq_iterres(U,1) }
    seq_cpat(str_hex(s),p,n)
    SeqSP[self]=p+SeqCPN
    return seq_iterres(seq_substr(s,p,p+SeqCPN),0)
}

function seq_s_html(self,tag,attr,value,hasattr,   s,r,v,i,n,u,h) {
    s=seq_this(self); if (EX) return U
    r=utf16("<" tag)
    if (hasattr) {
        v=tostr(value); if (EX || FAULT) return U
        v=str_hex(v); h=""; n=length(v)/4
        for (i=0;i<n;i++) {
            u=substr(v,4*i+1,4)
            h=h (u=="0022" ? utf16("&quot;") : u)
        }
        r=r utf16(" " attr "=\"") h utf16("\"")
    }
    return str16(r utf16(">") str_hex(s) utf16("</" tag ">"))
}

function seq_s_fromcharcode(argc,base,   i,n,x,r) {
    for (i=1;i<=argc;i++) {
        n=tonum(S[base+i]); if (EX || FAULT) return U
        if (same(n,NAN) || same(n,PINF) || same(n,NINF)) x=0
        else { x=N[n]; x=x<0 ? -int(-x) : int(x); x=x%65536; if (x<0) x+=65536 }
        r=r v_hex4(x)
    }
    return str16(r)
}

# Function.prototype.apply specialization for the common dense-array form of
# String.fromCodePoint.  It preserves ToNumber ordering and falls back to the
# ordinary path for accessors, holes, proxies or very large argument lists.
function seq_apply_fromcodepoint(y,   n,k,i,v,numid,x,total,nr,start,prev) {
    n=ALen[y]
    if (n<0 || n>5000000) return 0
    for (i=0;i<n;i++) {
        k=seq_k(i)
        if (!((y,k) in Attr) || index(Attr[y,k],"a")) return 0
        SeqApplyVal[i]=Prop[y,k]
    }
    nr=0; total=0; start=-1; prev=-1
    for (i=0;i<n;i++) {
        numid=tonum(SeqApplyVal[i])
        if (EX || FAULT) return U
        if (numid==NAN || numid==PINF || numid==NINF) return fail("RangeError","invalid code point")
        x=N[numid]
        if (x<0 || x>1114111 || x!=int(x)) return fail("RangeError","invalid code point")
        if (start<0) { start=x; prev=x }
        else if (x==prev+1) prev=x
        else { v_rlo[++nr]=start; v_rhi[nr]=prev; start=x; prev=x }
        total++
    }
    if (start>=0) { v_rlo[++nr]=start; v_rhi[nr]=prev }
    return str_compact_make(nr,total)
}

function seq_s_fromcodepoint(argc,base,   i,n,x,r) {
    for (i=1;i<=argc;i++) {
        n=tonum(S[base+i]); if (EX || FAULT) return U
        if (same(n,NAN) || same(n,PINF) || same(n,NINF)) return fail("RangeError","invalid code point")
        x=same(n,NZERO) ? 0 : N[n]
        if (x<0 || x>1114111 || x!=int(x)) return fail("RangeError","invalid code point")
        r=r seq_cpenc(x)
    }
    return str16(r)
}

function seq_s_raw(argc,base,   cooked,raw,len,r,i,v) {
    cooked=box(arg(base,argc,1)); if (EX) return U
    raw=get(cooked,SeqKRaw); if (EX || FAULT) return U
    raw=box(raw); if (EX) return U
    len=seq_len(raw); if (EX || FAULT) return U
    if (len<=0) return str("")
    for (i=0;;i++) {
        v=tostr(get(raw,seq_k(i)))
        if (EX || FAULT) return U
        r=r str_hex(v)
        if (i+1>=len) return str16(r)
        if (i+1<argc) {
            v=tostr(S[base+i+2])
            if (EX || FAULT) return U
            r=r str_hex(v)
        }
    }
}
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
    if (nm == "random") return num(rand())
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
# Collections: Map, Set, WeakMap, WeakSet, Map/Set iterators, Iterator and iterator helpers
# (map/filter/take/drop/flatMap/reduce/toArray/forEach/some/every/find, Iterator.from,
# Iterator.concat, Iterator.zip/zipKeyed, chunks/windows/join/includes, set methods,
# upsert methods, Map.groupBy).  Prefix: col.  Entry points: col_init(), col_call().
#
# Garbage collector interface (all object ids reachable from an object are enumerable):
#   col_slots(o)   number of traced slots of o (0 if o is not owned by this subsystem)
#   col_slot(o,i)  value id in slot i (1..col_slots(o)), 0 for an empty slot
#   col_weak(o)    true for WeakMap/WeakSet.  Their slots are ephemeron pairs: slot 2j-1 is
#                  the key and slot 2j its value (slot 2j is the key again for WeakSet is
#                  not stored: the value slot is 0).  The collector must not trace key
#                  slots for weak objects; trace a value slot only if its key survived.
#   col_drop(o,j)  removes entry j of a collection (call for weak entries whose key died)
# Storage: ColKey[o,j], ColVal[o,j], ColLive[o,j], ColN[o] (entries ever added), ColSize[o],
# ColIdx[o,normalizedKey] -> j.  Iterators: ColIM/ColIP/ColIT.  Helpers: ColA[h,i] i<=ColAn[h].

function col_init(   n,p,hp,wp,mp,sp,c,f) {
    ColZero=num(0)
    ColCls["Map"]=1; ColCls["Set"]=1; ColCls["WeakMap"]=1; ColCls["WeakSet"]=1
    ColCls["Iterator"]=1; ColCls["MapIterator"]=1; ColCls["SetIterator"]=1
    ColCls["IteratorHelper"]=1; ColCls["WrapForValidIterator"]=1
    c=ctor("Iterator",0)
    p=I[R,"Iterator.prototype"]
    remove(p,col_k("constructor"),0)
    accessor(p,col_k("constructor"),native("Iterator.constructorGet","get constructor",0),native("Iterator.constructorSet","set constructor",0),"c")
    accessor(p,W["toStringTag"],native("Iterator.tagGet","get [Symbol.toStringTag]",0),native("Iterator.tagSet","set [Symbol.toStringTag]",0),"c")
    define(p,W["iterator"],native("Iterator.symbolIterator","[Symbol.iterator]",0),"wc")
    if ("dispose" in W) define(p,W["dispose"],native("Iterator.symbolDispose","[Symbol.dispose]",0),"wc")
    method(c,"from","Iterator.from",1)
    method(c,"concat","Iterator.concat",0)
    method(c,"zip","Iterator.zip",1)
    method(c,"zipKeyed","Iterator.zipKeyed",1)
    method(p,"map","Iterator.map",1)
    method(p,"filter","Iterator.filter",1)
    method(p,"take","Iterator.take",1)
    method(p,"drop","Iterator.drop",1)
    method(p,"flatMap","Iterator.flatMap",1)
    method(p,"reduce","Iterator.reduce",1)
    method(p,"toArray","Iterator.toArray",0)
    method(p,"forEach","Iterator.forEach",1)
    method(p,"some","Iterator.some",1)
    method(p,"every","Iterator.every",1)
    method(p,"find","Iterator.find",1)
    method(p,"chunks","Iterator.chunks",1)
    method(p,"windows","Iterator.windows",1)
    method(p,"join","Iterator.join",1)
    method(p,"includes","Iterator.includes",1)
    hp=obj(p,"Object"); I[R,"IteratorHelper.prototype"]=hp
    method(hp,"next","IteratorHelper.next",0)
    method(hp,"return","IteratorHelper.return",0)
    define(hp,W["toStringTag"],str("Iterator Helper"),"c")
    wp=obj(p,"Object"); I[R,"WrapForValidIterator.prototype"]=wp
    method(wp,"next","WrapForValidIterator.next",0)
    method(wp,"return","WrapForValidIterator.return",0)
    mp=obj(p,"Object"); I[R,"MapIterator.prototype"]=mp
    method(mp,"next","MapIterator.next",0)
    define(mp,W["toStringTag"],str("Map Iterator"),"c")
    sp=obj(p,"Object"); I[R,"SetIterator.prototype"]=sp
    method(sp,"next","SetIterator.next",0)
    define(sp,W["toStringTag"],str("Set Iterator"),"c")

    c=ctor("Map",0); p=I[R,"Map.prototype"]
    method(c,"groupBy","Map.groupBy",2)
    accessor(c,W["species"],native("Map.species","get [Symbol.species]",0),U,"c")
    method(p,"get","Map.get",1)
    method(p,"set","Map.set",2)
    method(p,"has","Map.has",1)
    method(p,"delete","Map.delete",1)
    method(p,"clear","Map.clear",0)
    method(p,"entries","Map.entries",0)
    method(p,"forEach","Map.forEach",1)
    method(p,"keys","Map.keys",0)
    method(p,"values","Map.values",0)
    method(p,"getOrInsert","Map.getOrInsert",2)
    method(p,"getOrInsertComputed","Map.getOrInsertComputed",2)
    accessor(p,col_k("size"),native("Map.size","get size",0),U,"c")
    define(p,W["iterator"],get(p,col_k("entries")),"wc")
    define(p,W["toStringTag"],str("Map"),"c")

    c=ctor("Set",0); p=I[R,"Set.prototype"]
    accessor(c,W["species"],native("Set.species","get [Symbol.species]",0),U,"c")
    method(p,"has","Set.has",1)
    method(p,"add","Set.add",1)
    method(p,"delete","Set.delete",1)
    method(p,"clear","Set.clear",0)
    method(p,"entries","Set.entries",0)
    method(p,"forEach","Set.forEach",1)
    method(p,"values","Set.values",0)
    method(p,"union","Set.union",1)
    method(p,"intersection","Set.intersection",1)
    method(p,"difference","Set.difference",1)
    method(p,"symmetricDifference","Set.symmetricDifference",1)
    method(p,"isSubsetOf","Set.isSubsetOf",1)
    method(p,"isSupersetOf","Set.isSupersetOf",1)
    method(p,"isDisjointFrom","Set.isDisjointFrom",1)
    accessor(p,col_k("size"),native("Set.size","get size",0),U,"c")
    f=get(p,col_k("values"))
    define(p,col_k("keys"),f,"wc")
    define(p,W["iterator"],f,"wc")
    define(p,W["toStringTag"],str("Set"),"c")

    ctor("WeakMap",0); p=I[R,"WeakMap.prototype"]
    method(p,"delete","WeakMap.delete",1)
    method(p,"get","WeakMap.get",1)
    method(p,"set","WeakMap.set",2)
    method(p,"has","WeakMap.has",1)
    method(p,"getOrInsert","WeakMap.getOrInsert",2)
    method(p,"getOrInsertComputed","WeakMap.getOrInsertComputed",2)
    define(p,W["toStringTag"],str("WeakMap"),"c")

    ctor("WeakSet",0); p=I[R,"WeakSet.prototype"]
    method(p,"delete","WeakSet.delete",1)
    method(p,"has","WeakSet.has",1)
    method(p,"add","WeakSet.add",1)
    define(p,W["toStringTag"],str("WeakSet"),"c")
}

function col_call(name,self,argc,base,construct,   n,c,op,a1,a2) {
    n=index(name,".")
    c=n ? substr(name,1,n-1) : name
    if (!(c in ColCls)) return 0
    op=n ? substr(name,n+1) : ""
    a1=arg(base,argc,1); a2=arg(base,argc,2)
    if (c=="Map") return col_map(op,self,argc,base,construct,a1,a2)
    if (c=="Set") return col_set(op,self,argc,base,construct,a1,a2)
    if (c=="WeakMap") return col_weakmap(op,self,argc,base,construct,a1,a2)
    if (c=="WeakSet") return col_weakset(op,self,argc,base,construct,a1,a2)
    if (c=="Iterator") return col_iterator(op,self,argc,base,construct,a1,a2)
    if (c=="MapIterator") return col_itnext(self,"Map Iterator")
    if (c=="SetIterator") return col_itnext(self,"Set Iterator")
    if (c=="IteratorHelper") return op=="next" ? col_hnext(self) : col_hreturn(self)
    if (c=="WrapForValidIterator") return col_wrap(op,self)
    return 0
}

# ---- small utilities -------------------------------------------------------------------
function col_k(s) {
    if (!(s in ColK)) ColK[s]=str(s)
    return ColK[s]
}
function col_res(v,done,   o) {
    o=obj(I[R,"Object.prototype"],"Object")
    define(o,col_k("value"),v,"wec")
    define(o,col_k("done"),done ? TRUE : FALSE,"wec")
    return o
}
function col_callable(f) { return T[f]=="function" }
function col_length(a,   v) {
    v=get(a,col_k("length"))
    return EX || FAULT ? 0 : N[tonum(v)]+0
}
function col_this(s,kind) {
    if (isobj(s) && Kind[s]==kind) return s
    fail("TypeError","method called on incompatible receiver")
    return 0
}
function col_canon(k) {
    if (T[k]=="number" && k!=NAN && k!=PINF && k!=NINF && N[k]==0) return ColZero
    return k
}
function col_nk(k,   t) {
    t=T[k]
    if (t=="number") {
        if (k==NAN) return "nNaN"
        if (k==PINF) return "n+"
        if (k==NINF) return "n-"
        if (N[k]==0) return "n0"
        return "n" sprintf("%.17g",N[k])
    }
    if (t=="bigint") return "b" big_text(k)
    return "i" k
}
function col_canweak(k) {
    return isobj(k) || (T[k]=="symbol" && !(k in Registered))
}

# ---- entry storage -----------------------------------------------------------------------
function col_new(o,weak) {
    ColN[o]=0; ColSize[o]=0; ColWeak[o]=weak
    return o
}
function col_find(m,k,   nk) {
    nk=col_nk(k)
    return ((m,nk) in ColIdx) ? ColIdx[m,nk] : 0
}
function col_add(m,k,v,   i) {
    i=++ColN[m]
    ColKey[m,i]=k; ColVal[m,i]=v; ColLive[m,i]=1
    ColIdx[m,col_nk(k)]=i
    ColSize[m]++
    return i
}
function col_del(m,k,   i) {
    i=col_find(m,k)
    if (!i) return 0
    col_drop(m,i)
    return 1
}
function col_drop(m,i) {
    if (!ColLive[m,i]) return
    delete ColIdx[m,col_nk(ColKey[m,i])]
    ColLive[m,i]=0; ColKey[m,i]=0; ColVal[m,i]=0
    ColSize[m]--
}
function col_clear(m,   i) {
    for (i=1;i<=ColN[m];i++) col_drop(m,i)
}
function col_copy(s,r,   i) {
    for (i=1;i<=ColN[s];i++) if (ColLive[s,i]) col_add(r,ColKey[s,i],0)
}
function col_weak(o) { return ColWeak[o]+0 }
function col_slots(o,   k) {
    k=Kind[o]
    if (k=="Map" || k=="Set" || k=="WeakMap" || k=="WeakSet") return 2*ColN[o]
    if (k=="Map Iterator" || k=="Set Iterator") return 1
    if (k=="Iterator Helper") return ColAn[o]+(ColHK[o]=="zip" ? ColHC[o] : 0)
    if (k=="WrapForValidIterator") return 2
    return 0
}
function col_slot(o,i,   k,j) {
    k=Kind[o]
    if (k=="Map" || k=="Set" || k=="WeakMap" || k=="WeakSet") {
        j=int((i+1)/2)
        if (!ColLive[o,j]) return 0
        return i%2 ? ColKey[o,j] : ColVal[o,j]
    }
    if (k=="Map Iterator" || k=="Set Iterator") return ColIM[o]
    if (k=="Iterator Helper") {
        if (i<=ColAn[o]) return ColA[o,i]
        return ColHKey[o,i-ColAn[o]]
    }
    return ColA[o,i]
}

# ---- iterator protocol -------------------------------------------------------------------
function col_getmethod(o,key,   f) {
    if (o==U || o==NIL) { fail("TypeError","cannot read property of null or undefined"); return 0 }
    f=get(o,key)
    if (EX || FAULT) return 0
    if (f==U || f==NIL) return 0
    if (T[f]!="function") { fail("TypeError","not a function"); return 0 }
    return f
}
# Returns iterator object; its next method is left in ColNext.
function col_getiter(o,   m,it) {
    m=col_getmethod(o,W["iterator"])
    if (EX || FAULT) return U
    if (!m) return fail("TypeError","object is not iterable")
    it=invoke(m,o,0)
    if (EX || FAULT) return U
    if (!isobj(it)) return fail("TypeError","iterator is not an object")
    ColNext=get(it,col_k("next"))
    return it
}
function col_flatten(o,allowstr,   m,it) {
    if (!isobj(o) && !(allowstr && T[o]=="string")) return fail("TypeError","value is not an object")
    m=col_getmethod(o,W["iterator"])
    if (EX || FAULT) return U
    if (!m) it=o
    else {
        it=invoke(m,o,0)
        if (EX || FAULT) return U
        if (!isobj(it)) return fail("TypeError","iterator is not an object")
    }
    ColNext=get(it,col_k("next"))
    return it
}
# IteratorStepValue (readv=1) / IteratorStep (readv=0).  ColDone=1 when finished or failed.
function col_step(it,nx,readv,   r,d,v) {
    ColDone=1
    r=invoke(nx,it,0)
    if (EX || FAULT) return U
    if (!isobj(r)) return fail("TypeError","iterator result is not an object")
    d=get(r,col_k("done"))
    if (EX || FAULT) return U
    if (truth(d)) return U
    v=readv ? get(r,col_k("value")) : U
    if (EX || FAULT) return U
    ColDone=0
    return v
}
# IteratorClose with a throw completion in flight: EX is preserved.
function col_close_throw(it,   saved,f) {
    if (FAULT) return
    saved=EX; EX=0
    f=get(it,col_k("return"))
    if (!EX && !FAULT && f!=U && f!=NIL) invoke(f,it,0)
    if (!FAULT) EX=saved
}
# IteratorClose with a normal completion: failures set EX.
function col_close(it,   f,r) {
    f=get(it,col_k("return"))
    if (EX || FAULT) return U
    if (f==U || f==NIL) return U
    if (T[f]!="function") return fail("TypeError","iterator return is not callable")
    r=invoke(f,it,0)
    if (EX || FAULT) return U
    if (!isobj(r)) return fail("TypeError","iterator return result is not an object")
    return U
}
function col_vfail(o,name,msg) {
    fail(name,msg)
    col_close_throw(o)
    return U
}

# ---- Map ---------------------------------------------------------------------------------
function col_map(op,s,argc,base,construct,a1,a2,   m,i,k,v,proto,it,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor Map requires 'new'")
        proto=ordinary_proto(construct,"Map.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"Map"),0)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("set"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","Map.prototype.set is not a function")
        return col_fill(m,a1,adder,1)
    }
    if (op=="species") return s
    if (op=="groupBy") return col_groupby(a1,a2)
    m=col_this(s,"Map")
    if (!m) return U
    if (op=="get") { i=col_find(m,a1); return i ? ColVal[m,i] : U }
    if (op=="set") {
        k=col_canon(a1); i=col_find(m,k)
        if (i) ColVal[m,i]=a2
        else col_add(m,k,a2)
        return m
    }
    if (op=="has") return col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_del(m,a1) ? TRUE : FALSE
    if (op=="size") return num(ColSize[m])
    if (op=="clear") { col_clear(m); return U }
    if (op=="entries") return col_mkiter(m,"key+value","MapIterator.prototype","Map Iterator")
    if (op=="keys") return col_mkiter(m,"key","MapIterator.prototype","Map Iterator")
    if (op=="values") return col_mkiter(m,"value","MapIterator.prototype","Map Iterator")
    if (op=="forEach") return col_foreach(m,a1,a2,1)
    if (op=="getOrInsert") {
        k=col_canon(a1); i=col_find(m,k)
        if (i) return ColVal[m,i]
        col_add(m,k,a2)
        return a2
    }
    if (op=="getOrInsertComputed") {
        if (!col_callable(a2)) return fail("TypeError","callback is not a function")
        k=col_canon(a1); i=col_find(m,k)
        if (i) return ColVal[m,i]
        v=invoke(a2,U,1,k)
        if (EX || FAULT) return U
        i=col_find(m,k)
        if (i) ColVal[m,i]=v
        else col_add(m,k,v)
        return v
    }
    return 0
}
# AddEntriesFromIterable (pairs=1) or the Set/WeakSet element loop (pairs=0).
function col_fill(target,iterable,adder,pairs,   it,nx,item,k,v) {
    it=col_getiter(iterable)
    if (EX || FAULT) return U
    nx=ColNext
    for (;;) {
        item=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return target
        if (pairs) {
            if (!isobj(item)) return col_vfail(it,"TypeError","iterator value is not an entry object")
            k=get(item,col_k("0"))
            if (!EX && !FAULT) v=get(item,col_k("1"))
            if (!EX && !FAULT) invoke(adder,target,2,k,v)
        } else invoke(adder,target,1,item)
        if (EX || FAULT) { col_close_throw(it); return U }
    }
}
function col_foreach(m,cb,thisarg,withkey,   i,v) {
    if (!col_callable(cb)) return fail("TypeError","callback is not a function")
    for (i=1;i<=ColN[m];i++) {
        if (!ColLive[m,i]) continue
        v=withkey ? ColVal[m,i] : ColKey[m,i]
        invoke(cb,thisarg,3,v,ColKey[m,i],m)
        if (EX || FAULT) return U
    }
    return U
}
function col_groupby(items,cb,   it,nx,v,k,key,m,i,arr,n) {
    if (items==U || items==NIL) return fail("TypeError","items is null or undefined")
    if (!col_callable(cb)) return fail("TypeError","callback is not a function")
    m=col_new(obj(I[R,"Map.prototype"],"Map"),0)
    it=col_getiter(items)
    if (EX || FAULT) return U
    nx=ColNext
    for (k=0;;k++) {
        v=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return m
        key=invoke(cb,U,2,v,num(k))
        if (EX || FAULT) { col_close_throw(it); return U }
        key=col_canon(key)
        i=col_find(m,key)
        if (!i) { arr=array(); i=col_add(m,key,arr) }
        append(ColVal[m,i],v)
    }
}
function col_mkiter(m,kind,protoname,k,   it) {
    it=obj(I[R,protoname],k)
    ColIM[it]=m; ColIP[it]=0; ColIT[it]=kind
    return it
}
function col_itnext(it,k,   m,i,kind,a) {
    if (!isobj(it) || Kind[it]!=k) return fail("TypeError","next called on incompatible receiver")
    m=ColIM[it]
    if (!m) return col_res(U,1)
    i=ColIP[it]
    kind=ColIT[it]
    while (i<ColN[m]) {
        i++
        if (!ColLive[m,i]) continue
        ColIP[it]=i
        if (kind=="key") return col_res(ColKey[m,i],0)
        if (kind=="value") return col_res(k=="Set Iterator" ? ColKey[m,i] : ColVal[m,i],0)
        a=array(); append(a,ColKey[m,i]); append(a,k=="Set Iterator" ? ColKey[m,i] : ColVal[m,i])
        return col_res(a,0)
    }
    ColIP[it]=i; ColIM[it]=0
    return col_res(U,1)
}

# ---- Set ---------------------------------------------------------------------------------
function col_set(op,s,argc,base,construct,a1,a2,   m,k,proto,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor Set requires 'new'")
        proto=ordinary_proto(construct,"Set.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"Set"),0)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("add"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","Set.prototype.add is not a function")
        return col_fill(m,a1,adder,0)
    }
    if (op=="species") return s
    m=col_this(s,"Set")
    if (!m) return U
    if (op=="has") return col_find(m,a1) ? TRUE : FALSE
    if (op=="add") {
        k=col_canon(a1)
        if (!col_find(m,k)) col_add(m,k,0)
        return m
    }
    if (op=="delete") return col_del(m,a1) ? TRUE : FALSE
    if (op=="size") return num(ColSize[m])
    if (op=="clear") { col_clear(m); return U }
    if (op=="values") return col_mkiter(m,"value","SetIterator.prototype","Set Iterator")
    if (op=="entries") return col_mkiter(m,"key+value","SetIterator.prototype","Set Iterator")
    if (op=="forEach") return col_foreach(m,a1,a2,0)
    return col_setop(op,m,a1)
}
# GetSetRecord: results in ColRSize/ColRHas/ColRKeys; returns 1 on success.
function col_getsetrec(o,   raw,n,h,kf) {
    if (!isobj(o)) { fail("TypeError","set-like argument is not an object"); return 0 }
    raw=get(o,col_k("size"))
    if (EX || FAULT) return 0
    n=tonum(raw)
    if (EX || FAULT) return 0
    if (n==NAN) { fail("TypeError","size is NaN"); return 0 }
    if (n==PINF) ColRSize=9e18
    else if (n==NINF) ColRSize=-1
    else ColRSize=int(N[n]+0)
    if (ColRSize<0) { fail("RangeError","size is negative"); return 0 }
    h=get(o,col_k("has"))
    if (EX || FAULT) return 0
    if (!col_callable(h)) { fail("TypeError","has is not a function"); return 0 }
    kf=get(o,col_k("keys"))
    if (EX || FAULT) return 0
    if (!col_callable(kf)) { fail("TypeError","keys is not a function"); return 0 }
    ColRHas=h; ColRKeys=kf
    return 1
}
function col_keysiter(o,kf,   it) {
    it=invoke(kf,o,0)
    if (EX || FAULT) return U
    if (!isobj(it)) return fail("TypeError","keys() result is not an object")
    ColNext=get(it,col_k("next"))
    return it
}
function col_newset() { return col_new(obj(I[R,"Set.prototype"],"Set"),0) }
function col_setop(op,s,other,   osz,ohas,okeys,it,nx,r,i,e,v,thissz,src) {
    if (op!="union" && op!="intersection" && op!="difference" && op!="symmetricDifference" && op!="isSubsetOf" && op!="isSupersetOf" && op!="isDisjointFrom") return 0
    if (!col_getsetrec(other)) return U
    osz=ColRSize; ohas=ColRHas; okeys=ColRKeys
    thissz=ColSize[s]
    if (op=="isSupersetOf" && thissz<osz) return FALSE
    if (op=="union" || op=="symmetricDifference" || op=="isSupersetOf" || (op=="intersection" && thissz>osz) || (op=="difference" && thissz>osz) || (op=="isDisjointFrom" && thissz>osz)) {
        it=col_keysiter(other,okeys)
        if (EX || FAULT) return U
        nx=ColNext
    }
    if (op=="union") {
        r=col_newset(); col_copy(s,r)
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            v=col_canon(v)
            if (!col_find(r,v)) col_add(r,v,0)
        }
    }
    if (op=="symmetricDifference") {
        r=col_newset(); col_copy(s,r)
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            v=col_canon(v)
            if (col_find(s,v)) col_del(r,v)
            else if (!col_find(r,v)) col_add(r,v,0)
        }
    }
    if (op=="isSupersetOf") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return TRUE
            if (!col_find(s,col_canon(v))) { col_close(it); return EX || FAULT ? U : FALSE }
        }
    }
    if (op=="isSubsetOf" && thissz>osz) return FALSE
    if (op=="intersection") r=col_newset()
    else if (op=="difference") { r=col_newset(); col_copy(s,r) }
    if (thissz<=osz) {
        i=0
        src=(op=="difference") ? r : s
        while (i<ColN[src]) {
            i++
            if (!ColLive[src,i]) continue
            e=ColKey[src,i]
            v=invoke(ohas,other,1,e)
            if (EX || FAULT) return U
            v=truth(v)
            if (op=="intersection") { if (v && !col_find(r,e)) col_add(r,e,0) }
            else if (op=="difference") { if (v) col_del(r,e) }
            else if (op=="isSubsetOf") { if (!v) return FALSE }
            else if (v) return FALSE
        }
        if (op=="isSubsetOf" || op=="isDisjointFrom") return TRUE
        return r
    }
    for (;;) {
        v=col_step(it,nx,1)
        if (EX || FAULT) return U
        if (ColDone) return op=="isDisjointFrom" ? TRUE : r
        v=col_canon(v)
        if (op=="intersection") { if (col_find(s,v) && !col_find(r,v)) col_add(r,v,0) }
        else if (op=="difference") col_del(r,v)
        else if (col_find(s,v)) { col_close(it); return EX || FAULT ? U : FALSE }
    }
}

# ---- WeakMap / WeakSet -------------------------------------------------------------------
function col_weakmap(op,s,argc,base,construct,a1,a2,   m,i,proto,adder,v) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor WeakMap requires 'new'")
        proto=ordinary_proto(construct,"WeakMap.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"WeakMap"),1)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("set"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","WeakMap.prototype.set is not a function")
        return col_fill(m,a1,adder,1)
    }
    m=col_this(s,"WeakMap")
    if (!m) return U
    if (op=="get") { i=col_canweak(a1) ? col_find(m,a1) : 0; return i ? ColVal[m,i] : U }
    if (op=="has") return col_canweak(a1) && col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_canweak(a1) && col_del(m,a1) ? TRUE : FALSE
    if (op=="set") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        i=col_find(m,a1)
        if (i) ColVal[m,i]=a2
        else col_add(m,a1,a2)
        return m
    }
    if (op=="getOrInsert") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        i=col_find(m,a1)
        if (i) return ColVal[m,i]
        col_add(m,a1,a2)
        return a2
    }
    if (op=="getOrInsertComputed") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used as weak map key")
        if (!col_callable(a2)) return fail("TypeError","callback is not a function")
        i=col_find(m,a1)
        if (i) return ColVal[m,i]
        v=invoke(a2,U,1,a1)
        if (EX || FAULT) return U
        i=col_find(m,a1)
        if (i) ColVal[m,i]=v
        else col_add(m,a1,v)
        return v
    }
    return 0
}
function col_weakset(op,s,argc,base,construct,a1,a2,   m,proto,adder) {
    if (op=="") {
        if (!construct) return fail("TypeError","Constructor WeakSet requires 'new'")
        proto=ordinary_proto(construct,"WeakSet.prototype")
        if (EX || FAULT) return U
        m=col_new(obj(proto,"WeakSet"),1)
        if (a1==U || a1==NIL) return m
        adder=get(m,col_k("add"))
        if (EX || FAULT) return U
        if (!col_callable(adder)) return fail("TypeError","WeakSet.prototype.add is not a function")
        return col_fill(m,a1,adder,0)
    }
    m=col_this(s,"WeakSet")
    if (!m) return U
    if (op=="has") return col_canweak(a1) && col_find(m,a1) ? TRUE : FALSE
    if (op=="delete") return col_canweak(a1) && col_del(m,a1) ? TRUE : FALSE
    if (op=="add") {
        if (!col_canweak(a1)) return fail("TypeError","invalid value used in weak set")
        if (!col_find(m,a1)) col_add(m,a1,0)
        return m
    }
    return 0
}

# ---- Iterator constructor, statics and prototype methods ---------------------------------
function col_iterator(op,s,argc,base,construct,a1,a2,   proto,o,it,nx,i,v,r,acc,n,sep,lim,inf,first,sk,skipped) {
    if (op=="") {
        if (!construct || construct==I[R,"Iterator"]) return fail("TypeError","Iterator is an abstract class")
        proto=ordinary_proto(construct,"Iterator.prototype")
        if (EX || FAULT) return U
        return obj(proto,"Object")
    }
    if (op=="constructorGet") return I[R,"Iterator"]
    if (op=="tagGet") return str("Iterator")
    if (op=="constructorSet") return col_ignoreproto(s,"constructor",a1)
    if (op=="tagSet") return col_ignoreproto(s,"@@toStringTag",a1)
    if (op=="symbolIterator") return s
    if (op=="symbolDispose") {
        if (!isobj(s)) return fail("TypeError","receiver is not an object")
        r=col_getmethod(s,col_k("return"))
        if (EX || FAULT || !r) return U
        invoke(r,s,0)
        return U
    }
    if (op=="from") return col_from(a1)
    if (op=="concat") return col_concat(argc,base)
    if (op=="zip") return col_zip(0,a1,a2)
    if (op=="zipKeyed") return col_zip(1,a1,a2)
    if (!isobj(s)) return fail("TypeError","Iterator.prototype method called on non-object")
    o=s
    if (op=="map" || op=="filter" || op=="flatMap") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","callback is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx); ColA[i,3]=a1
        return i
    }
    if (op=="take" || op=="drop") {
        lim=tonum(a1)
        if (EX || FAULT) { col_close_throw(o); return U }
        if (lim==NAN) return col_vfail(o,"RangeError","limit is NaN")
        inf=0
        if (lim==PINF) inf=1
        else if (lim==NINF) return col_vfail(o,"RangeError","limit is negative")
        else {
            if (N[lim]>9007199254740991) return col_vfail(o,"RangeError","limit too large")
            lim=int(N[lim]+0)
            if (lim<0) return col_vfail(o,"RangeError","limit is negative")
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx)
        ColHL[i]=inf ? 0 : lim; ColHInf[i]=inf
        return i
    }
    if (op=="chunks" || op=="windows") {
        if (T[a1]!="number") return col_vfail(o,"TypeError","size is not a number")
        if (a1==NAN || a1==PINF || a1==NINF || N[a1]!=int(N[a1])) return col_vfail(o,"TypeError","size is not an integer")
        if (N[a1]<1 || N[a1]>4294967295) return col_vfail(o,"RangeError","size out of range")
        sk=0
        if (op=="windows") {
            if (a2==U) sk=0
            else if (T[a2]=="string" && text(a2)=="only-full") sk=0
            else if (T[a2]=="string" && text(a2)=="allow-partial") sk=1
            else return col_vfail(o,"TypeError","invalid undersized option")
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        i=col_hnew(op,o,nx)
        ColHL[i]=N[a1]+0; ColHM[i]=sk
        return i
    }
    if (op=="join") {
        if (a1==U) sep=str_hex(str(","))
        else {
            sep=tostr(a1)
            if (EX || FAULT) { col_close_throw(o); return U }
            sep=str_hex(sep)
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        acc=""; first=1
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return str16(acc)
            if (!first) acc=acc sep
            first=0
            if (v!=U && v!=NIL) {
                r=tostr(v)
                if (EX || FAULT) { col_close_throw(o); return U }
                acc=acc str_hex(r)
            }
        }
    }
    if (op=="includes") {
        skipped=0; sk=0; inf=0
        if (a2!=U) {
            if (T[a2]!="number") return col_vfail(o,"TypeError","skippedElements is not a number")
            if (a2==PINF) inf=1
            else if (a2==NINF) return col_vfail(o,"RangeError","skippedElements is negative")
            else if (a2==NAN || N[a2]!=int(N[a2])) return col_vfail(o,"TypeError","skippedElements is not an integer")
            else if (N[a2]<0) return col_vfail(o,"RangeError","skippedElements is negative")
            else if (N[a2]>9007199254740991) return col_vfail(o,"RangeError","skippedElements too large")
            else sk=N[a2]+0
        }
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        n=col_nk(a1)
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return FALSE
            if (!inf && skipped>=sk) {
                if (col_nk(v)==n) { col_close(o); return EX || FAULT ? U : TRUE }
            } else skipped++
        }
    }
    if (op=="toArray") {
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        r=array()
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return r
            append(r,v)
        }
    }
    if (op=="reduce") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","reducer is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        if (argc<2) {
            acc=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return fail("TypeError","reduce of empty iterator with no initial value")
            n=1
        } else { acc=a2; n=0 }
        for (;;) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return acc
            acc=invoke(a1,U,3,acc,v,num(n))
            if (EX || FAULT) { col_close_throw(o); return U }
            n++
        }
    }
    if (op=="forEach" || op=="some" || op=="every" || op=="find") {
        if (!col_callable(a1)) return col_vfail(o,"TypeError","callback is not a function")
        nx=get(o,col_k("next"))
        if (EX || FAULT) return U
        for (n=0;;n++) {
            v=col_step(o,nx,1)
            if (EX || FAULT) return U
            if (ColDone) return op=="some" ? FALSE : (op=="every" ? TRUE : U)
            r=invoke(a1,U,2,v,num(n))
            if (EX || FAULT) { col_close_throw(o); return U }
            if (op=="forEach") continue
            r=truth(r)
            if (op=="some" && r) { col_close(o); return EX || FAULT ? U : TRUE }
            if (op=="every" && !r) { col_close(o); return EX || FAULT ? U : FALSE }
            if (op=="find" && r) { col_close(o); return EX || FAULT ? U : v }
        }
    }
    return 0
}
function col_ignoreproto(t,key,v,   k) {
    if (!isobj(t)) return fail("TypeError","receiver is not an object")
    if (t==I[R,"Iterator.prototype"]) return fail("TypeError","cannot assign to Iterator.prototype")
    k=key=="@@toStringTag" ? W["toStringTag"] : col_k(key)
    if (!own(t,k)) {
        if (!define(t,k,v,"wec")) return fail("TypeError","cannot define property")
    } else put(t,k,v,1)
    return U
}
function col_from(o,   it,nx,p,w) {
    it=col_flatten(o,1)
    if (EX || FAULT) return U
    nx=ColNext
    p=ob_gpo(it)
    if (EX || FAULT) return U
    while (p && p!=NIL && p!=U) {
        if (p==I[R,"Iterator.prototype"]) return it
        p=ob_gpo(p)
        if (EX || FAULT) return U
    }
    w=obj(I[R,"WrapForValidIterator.prototype"],"WrapForValidIterator")
    ColA[w,1]=it; ColA[w,2]=nx; ColAn[w]=2
    return w
}
function col_wrap(op,s,   it,f) {
    if (!isobj(s) || Kind[s]!="WrapForValidIterator") return fail("TypeError","incompatible receiver")
    it=ColA[s,1]
    if (op=="next") return invoke(ColA[s,2],it,0)
    f=col_getmethod(it,col_k("return"))
    if (EX || FAULT) return U
    if (!f) return col_res(U,1)
    return invoke(f,it,0)
}
function col_concat(argc,base,   h,i,item,m) {
    h=col_hnew("concat",0,0)
    for (i=1;i<=argc;i++) {
        item=S[base+i]
        if (!isobj(item)) return fail("TypeError","Iterator.concat argument is not an object")
        m=col_getmethod(item,W["iterator"])
        if (EX || FAULT) return U
        if (!m) return fail("TypeError","Iterator.concat argument is not iterable")
        ColA[h,5+2*i-1]=item; ColA[h,5+2*i]=m
        ColAn[h]=5+2*i
    }
    ColHC[h]=argc
    return h
}

# ---- Iterator.zip / zipKeyed -------------------------------------------------------------
function col_closeall(h,thrown,   i) {
    for (i=ColHC[h];i>=1;i--) {
        if (!ColHO[h,i]) continue
        ColHO[h,i]=0
        if (thrown) col_close_throw(ColA[h,5+3*(i-1)+1])
        else {
            col_close(ColA[h,5+3*(i-1)+1])
            if (EX || FAULT) thrown=1
        }
    }
}
function col_zipadd(h,it,nx,   n) {
    n=++ColHC[h]
    ColA[h,5+3*(n-1)+1]=it; ColA[h,5+3*(n-1)+2]=nx; ColA[h,5+3*(n-1)+3]=U
    ColAn[h]=5+3*n
    ColHO[h,n]=1; ColHX[h,n]=0
}
function col_zip(keyed,iterables,options,   mode,padopt,h,inp,nx,v,it,n,i,len,key,pit,pnx,using,klist) {
    if (!isobj(iterables)) return fail("TypeError","iterables is not an object")
    mode=U
    if (options!=U) {
        if (!isobj(options)) return fail("TypeError","options is not an object")
        mode=get(options,col_k("mode"))
        if (EX || FAULT) return U
    }
    if (mode==U) mode="shortest"
    else if (T[mode]!="string") return fail("TypeError","invalid zip mode")
    else mode=text(mode)
    if (mode!="shortest" && mode!="longest" && mode!="strict") return fail("TypeError","invalid zip mode")
    padopt=U
    if (mode=="longest") {
        padopt=get(options,col_k("padding"))
        if (EX || FAULT) return U
        if (padopt!=U && !isobj(padopt)) return fail("TypeError","padding is not an object")
    }
    h=col_hnew("zip",0,0)
    ColHM[h]=mode; ColHKeyed[h]=keyed
    if (!keyed) {
        inp=col_getiter(iterables)
        if (EX || FAULT) return U
        nx=ColNext
        for (;;) {
            v=col_step(inp,nx,1)
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (ColDone) break
            it=col_flatten(v,0)
            if (EX || FAULT) { col_closeall(h,1); col_close_throw(inp); return U }
            col_zipadd(h,it,ColNext)
        }
    } else {
        klist=keys(iterables,0,1)
        if (EX || FAULT) return U
        len=col_length(klist)
        for (i=0;i<len;i++) {
            key=get(klist,col_k(i ""))
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (!ob_getown(iterables,key)) {
                if (EX || FAULT) { col_closeall(h,1); return U }
                continue
            }
            if (!index(ObF,"e")) continue
            v=get(iterables,key)
            if (EX || FAULT) { col_closeall(h,1); return U }
            if (v==U) continue
            it=col_flatten(v,0)
            if (EX || FAULT) { col_closeall(h,1); return U }
            col_zipadd(h,it,ColNext)
            ColHKey[h,ColHC[h]]=key
        }
    }
    n=ColHC[h]
    if (mode=="longest" && padopt!=U) {
        if (!keyed) {
            pit=col_getiter(padopt)
            if (EX || FAULT) { col_closeall(h,1); return U }
            pnx=ColNext; using=1
            for (i=1;i<=n;i++) {
                if (using) {
                    v=col_step(pit,pnx,1)
                    if (EX || FAULT) { col_closeall(h,1); return U }
                    if (ColDone) using=0
                    else ColA[h,5+3*(i-1)+3]=v
                }
            }
            if (using) {
                col_close(pit)
                if (EX || FAULT) { col_closeall(h,1); return U }
            }
        } else {
            for (i=1;i<=n;i++) {
                v=get(padopt,ColHKey[h,i])
                if (EX || FAULT) { col_closeall(h,1); return U }
                ColA[h,5+3*(i-1)+3]=v
            }
        }
    }
    ColHOC[h]=n
    return h
}
function col_zipstep(h,   n,i,k,mode,v,res,o,a,thrown) {
    n=ColHC[h]; mode=ColHM[h]
    ColDone=1
    if (n==0) return U
    for (i=1;i<=n;i++) {
        if (ColHX[h,i]) { res[i]=ColA[h,5+3*(i-1)+3]; continue }
        v=col_step(ColA[h,5+3*(i-1)+1],ColA[h,5+3*(i-1)+2],1)
        if (EX || FAULT) { ColHO[h,i]=0; col_closeall(h,1); ColDone=1; return U }
        if (!ColDone) { res[i]=v; continue }
        ColHO[h,i]=0; ColHOC[h]--
        if (mode=="shortest") { col_closeall(h,0); ColDone=1; return U }
        if (mode=="strict") {
            if (i!=1) { fail("TypeError","zip iterators have different lengths"); col_closeall(h,1); ColDone=1; return U }
            for (k=2;k<=n;k++) {
                col_step(ColA[h,5+3*(k-1)+1],ColA[h,5+3*(k-1)+2],0)
                if (EX || FAULT) { ColHO[h,k]=0; col_closeall(h,1); ColDone=1; return U }
                if (ColDone) { ColHO[h,k]=0; ColHOC[h]-- }
                else { fail("TypeError","zip iterators have different lengths"); col_closeall(h,1); ColDone=1; return U }
            }
            ColDone=1
            return U
        }
        if (ColHOC[h]==0) { ColDone=1; return U }
        ColHX[h,i]=1
        res[i]=ColA[h,5+3*(i-1)+3]
    }
    if (ColHKeyed[h]) {
        o=obj(NIL,"Object")
        for (i=1;i<=n;i++) define(o,ColHKey[h,i],res[i],"wec")
    } else {
        o=array()
        for (i=1;i<=n;i++) append(o,res[i])
    }
    ColDone=0
    return o
}

# ---- iterator helper objects -------------------------------------------------------------
function col_hnew(kind,it,nx,   h) {
    h=obj(I[R,"IteratorHelper.prototype"],"Iterator Helper")
    ColHS[h]="start"; ColHK[h]=kind
    ColA[h,1]=it; ColA[h,2]=nx; ColA[h,3]=0; ColA[h,4]=0; ColA[h,5]=0; ColAn[h]=5
    ColHN[h]=0; ColHB[h]=0; ColHF[h]=0; ColHI[h]=0; ColHC[h]=0; ColHL[h]=0; ColHInf[h]=0
    return h
}
function col_hnext(h,   v) {
    if (!isobj(h) || Kind[h]!="Iterator Helper") return fail("TypeError","next called on incompatible receiver")
    if (ColHS[h]=="running") return fail("TypeError","generator is already running")
    if (ColHS[h]=="done") return col_res(U,1)
    ColHS[h]="running"
    v=col_hstep(h)
    if (EX || FAULT) { ColHS[h]="done"; return U }
    if (ColDone) { ColHS[h]="done"; return col_res(U,1) }
    ColHS[h]="yield"
    return col_res(v,0)
}
function col_hreturn(h,   s,k) {
    if (!isobj(h) || Kind[h]!="Iterator Helper") return fail("TypeError","return called on incompatible receiver")
    s=ColHS[h]
    if (s=="running") return fail("TypeError","generator is already running")
    if (s=="done") return col_res(U,1)
    k=ColHK[h]
    ColHS[h]=s=="start" ? "done" : "running"
    if (k=="concat") { if (s!="start") col_close(ColA[h,1]) }
    else if (k=="zip") col_closeall(h,0)
    else if (k=="flatMap" && s!="start" && ColA[h,4]) {
        col_close(ColA[h,4])
        if (EX || FAULT) col_close_throw(ColA[h,1])
        else col_close(ColA[h,1])
    } else col_close(ColA[h,1])
    ColHS[h]="done"
    if (EX || FAULT) return U
    return col_res(U,1)
}
function col_buf_array(h,   a,j) {
    a=array()
    for (j=1;j<=ColHB[h];j++) append(a,ColA[h,5+j])
    return a
}
# One generator resumption.  Returns the yielded value with ColDone=0, or ColDone=1 when the
# closure returned; EX is set when it threw.
function col_hstep(h,   k,it,nx,v,r,m,inner,j) {
    k=ColHK[h]
    it=ColA[h,1]; nx=ColA[h,2]
    if (ColHF[h]) { ColDone=1; return U }
    if (k=="map") {
        v=col_step(it,nx,1)
        if (EX || FAULT || ColDone) return U
        r=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
        if (EX || FAULT) { col_close_throw(it); return U }
        ColHN[h]++; ColDone=0
        return r
    }
    if (k=="filter") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT || ColDone) return U
            r=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
            if (EX || FAULT) { col_close_throw(it); return U }
            ColHN[h]++
            if (truth(r)) { ColDone=0; return v }
        }
    }
    if (k=="take") {
        if (!ColHInf[h]) {
            if (ColHL[h]==0) { col_close(it); ColDone=1; return U }
            ColHL[h]--
        }
        return col_step(it,nx,1)
    }
    if (k=="drop") {
        while (ColHInf[h] || ColHL[h]>0) {
            if (!ColHInf[h]) ColHL[h]--
            col_step(it,nx,0)
            if (EX || FAULT || ColDone) return U
        }
        return col_step(it,nx,1)
    }
    if (k=="flatMap") {
        for (;;) {
            inner=ColA[h,4]
            if (inner) {
                v=col_step(inner,ColA[h,5],1)
                if (EX || FAULT) { col_close_throw(it); return U }
                if (!ColDone) return v
                ColA[h,4]=0
            }
            v=col_step(it,nx,1)
            if (EX || FAULT || ColDone) return U
            m=invoke(ColA[h,3],U,2,v,num(ColHN[h]))
            if (EX || FAULT) { col_close_throw(it); return U }
            ColHN[h]++
            inner=col_flatten(m,0)
            if (EX || FAULT) { col_close_throw(it); return U }
            ColA[h,4]=inner; ColA[h,5]=ColNext
        }
    }
    if (k=="chunks") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) {
                if (ColHB[h]>0) { ColHF[h]=1; ColDone=0; return col_buf_array(h) }
                return U
            }
            ColHB[h]++; ColA[h,5+ColHB[h]]=v; ColAn[h]=5+ColHB[h]
            if (ColHB[h]==ColHL[h]) {
                r=col_buf_array(h)
                ColHB[h]=0; ColAn[h]=5
                ColDone=0
                return r
            }
        }
    }
    if (k=="windows") {
        for (;;) {
            v=col_step(it,nx,1)
            if (EX || FAULT) return U
            if (ColDone) {
                if (ColHM[h] && ColHB[h]>0 && ColHB[h]<ColHL[h]) { ColHF[h]=1; ColDone=0; return col_buf_array(h) }
                return U
            }
            if (ColHB[h]==ColHL[h]) {
                for (j=1;j<ColHB[h];j++) ColA[h,5+j]=ColA[h,5+j+1]
                ColHB[h]--
            }
            ColHB[h]++; ColA[h,5+ColHB[h]]=v; ColAn[h]=5+ColHB[h]
            if (ColHB[h]==ColHL[h]) { ColDone=0; return col_buf_array(h) }
        }
    }
    if (k=="concat") {
        for (;;) {
            if (it) {
                v=col_step(it,nx,1)
                if (EX || FAULT) return U
                if (!ColDone) return v
                ColA[h,1]=0; ColA[h,2]=0
                ColHI[h]++
            }
            if (ColHI[h]>=ColHC[h]) { ColDone=1; return U }
            j=ColHI[h]+1
            it=invoke(ColA[h,5+2*j],ColA[h,5+2*j-1],0)
            if (EX || FAULT) return U
            if (!isobj(it)) return fail("TypeError","iterator is not an object")
            nx=get(it,col_k("next"))
            if (EX || FAULT) return U
            ColA[h,1]=it; ColA[h,2]=nx
        }
    }
    if (k=="zip") return col_zipstep(h)
    return unsupported("iterator helper " k)
}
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
# gc.awk - WeakRef, FinalizationRegistry and the tracing collector.  Prefix: gc / Gc.
#
# Entry points
#   gc_init()                      per realm: install WeakRef and FinalizationRegistry.
#   gc_call(name,self,argc,base,construct)   builtin dispatch; 0 when `name` is not ours.
#   gc_checkpoint()                safe-point collection when the allocation threshold passed.
#                                  The VM calls `if (NID>GcLimit && !GcNest) gc_checkpoint()`
#                                  between instructions; the function re-checks every guard.
#   gc_job_end()                   end of a job / synchronous script run: ClearKeptObjects,
#                                  then gc_checkpoint().
#
# Safe-point contract.  A collection may only run while no AWK variable outside the tables
# listed below holds a JS id, i.e. when GcNest==0.  GcNest counts every native dispatch and
# every AWK->VM re-entry (vm_apply); the interpreter loop entered from the program top
# level and the job loop between jobs are the only places that run with GcNest==0.
#
# What is traced (everything else is treated as holding no JS ids):
#   roots     EX, the operand stack S/Base/Ref up to SP, frames 1..FP (Env Receiver Target
#             Completion AsyncResult CurrentFn Pending RunningGen CatchEnv), realms (I Global
#             HostObject RootEnv SeqObjToString), modules (ModuleEnv Namespace DeferNS
#             ModuleValue ModuleEvalP ModuleErr ModuleFail ModMeta), template objects (ItTpl),
#             the promise job queue, the WeakRef kept-alive set.
#   objects   Proto, own properties (ObK/Prop/Getter/Setter), proxies, function closures
#             (Captured ArrowThis HomeObject Bound*), native function slots, promises and their
#             reaction/capability/combinator records, suspended async/generator activations
#             (Save*), iterator and for-in records, Array iterators, Map/Set/WeakMap/WeakSet
#             and iterator helpers (through col_slots/col_slot), WeakRef, FinalizationRegistry,
#             classes (Cls*, private elements Priv*), mapped arguments (ArgEnv), async generator queues,
#             RegExp string iterators, typed arrays/DataViews (TaBuf/DvBuf),
#             disposal stacks and ShadowRealm (extra_trace/dispose_trace in disposal.awk).
#   envs      Outer, WithObj, Cell/Actual values, import aliases.
# Symbols are never collected (a registered or well-known symbol can be reconstructed, and a
# collector is always allowed to keep a weak target alive).  Strings, numbers and BigInts are
# interned primitives and are not managed.
#
# Weak semantics.  WeakRef targets, FinalizationRegistry targets and unregister tokens are
# weak; held values and cleanup callbacks are strong while the registry is live.  WeakMap and
# WeakSet are ephemerons: a value is traced only once its key is live.  After tracing, dead
# targets are cleared, dead cells enqueue job_enqueue_call(cleanup,U,1,held), and dead weak
# entries are removed with col_drop().  Dead objects are emptied (Kind "Collected", null
# prototype, no properties) so a missed edge degrades to a visible fault, never a crash.
#
# Debug: set JS_AWK_GC_STRESS=1 to collect at every safe point.

function gc_init(   wp, fp, c) {
    if (!GcStep) {
        GcStep = 20000; GcTrig = 20000
        GcStress = ENVIRON["JS_AWK_GC_STRESS"] != "" ? 1 : 0
        GcLimit = GcStress ? 0 : GcStep
    }
    if (!GcBufTrig) GcBufTrig = 262144
    if (!GcZInit) { GcZInit = 1; GcZDepth = 0; GcZProtect[0] = 0; GcZGen[0] = 0 }
    c = ctor("WeakRef", 1); wp = I[R, "WeakRef.prototype"]
    method(wp, "deref", "WeakRef.prototype.deref", 0)
    define(wp, W["toStringTag"], str("WeakRef"), "c")
    c = ctor("FinalizationRegistry", 1); fp = I[R, "FinalizationRegistry.prototype"]
    method(fp, "register", "FinalizationRegistry.prototype.register", 2)
    method(fp, "unregister", "FinalizationRegistry.prototype.unregister", 1)
    define(fp, W["toStringTag"], str("FinalizationRegistry"), "c")
}

function gc_call(name, self, argc, base, construct,   x, y, z) {
    if (name != "WeakRef" && name != "FinalizationRegistry" && substr(name, 1, 8) != "WeakRef." && substr(name, 1, 21) != "FinalizationRegistry.") return 0
    x = arg(base, argc, 1); y = arg(base, argc, 2); z = arg(base, argc, 3)
    if (name == "WeakRef") return gc_new_ref(x, construct)
    if (name == "WeakRef.prototype.deref") return gc_deref(self)
    if (name == "FinalizationRegistry") return gc_new_registry(x, construct)
    if (name == "FinalizationRegistry.prototype.register") return gc_register(self, x, y, z)
    if (name == "FinalizationRegistry.prototype.unregister") return gc_unregister(self, x)
    return 0
}

# ---------------------------------------------------------------- WeakRef

# CanBeHeldWeakly: an object, or a symbol that is not in the global symbol registry.
function gc_weakable(v) {
    return isobj(v) || (T[v] == "symbol" && !(v in Registered))
}
function gc_collectable(v) { return T[v] == "object" || T[v] == "function" }

function gc_new_ref(target, nt,   proto, o) {
    if (!nt) return fail("TypeError", "WeakRef constructor requires 'new'")
    if (!gc_weakable(target)) return fail("TypeError", "WeakRef target cannot be held weakly")
    proto = ordinary_proto(nt, "WeakRef.prototype")
    if (EX || FAULT) return U
    o = obj(proto, "WeakRef")
    GcWRT[o] = target
    GcWRL[++GcWRN] = o
    gc_keep(target)
    return o
}

function gc_deref(self,   t) {
    if (!isobj(self) || !(self in GcWRT)) return fail("TypeError", "WeakRef.prototype.deref called on incompatible receiver")
    t = GcWRT[self]
    if (!t) return U
    gc_keep(t)
    return t
}

# AddToKeptObjects: the target survives until the current job ends.
function gc_keep(v) {
    if (gc_collectable(v)) GcKept[++GcKeptN] = v
}

# ---------------------------------------------------------------- FinalizationRegistry

function gc_new_registry(cb, nt,   proto, o) {
    if (!nt) return fail("TypeError", "FinalizationRegistry constructor requires 'new'")
    if (!callable(cb)) return fail("TypeError", "cleanup callback is not callable")
    proto = ordinary_proto(nt, "FinalizationRegistry.prototype")
    if (EX || FAULT) return U
    o = obj(proto, "FinalizationRegistry")
    GcFRCb[o] = cb; GcFRCn[o] = 0
    GcFRL[++GcFRN] = o
    return o
}

function gc_register(self, target, held, token,   c) {
    if (!isobj(self) || !(self in GcFRCb)) return fail("TypeError", "FinalizationRegistry.prototype.register called on incompatible receiver")
    if (!gc_weakable(target)) return fail("TypeError", "register target cannot be held weakly")
    if (same(target, held)) return fail("TypeError", "target and held value must differ")
    if (!gc_weakable(token)) {
        if (token != U) return fail("TypeError", "unregister token cannot be held weakly")
        token = 0
    }
    c = ++GcCellN
    GcCT[c] = target; GcCH[c] = held; GcCK[c] = token
    GcFRC[self, ++GcFRCn[self]] = c
    return U
}

function gc_unregister(self, token,   i, c, n, removed) {
    if (!isobj(self) || !(self in GcFRCb)) return fail("TypeError", "FinalizationRegistry.prototype.unregister called on incompatible receiver")
    if (!gc_weakable(token)) return fail("TypeError", "unregister token cannot be held weakly")
    n = GcFRCn[self]; removed = 0
    for (i = 1; i <= n; i++) {
        c = GcFRC[self, i]
        if (c && GcCK[c] == token) { gc_cell_free(c); GcFRC[self, i] = 0; removed = 1 }
    }
    return bool(removed)
}

function gc_cell_free(c) {
    delete GcCT[c]; delete GcCH[c]; delete GcCK[c]
}

# ---------------------------------------------------------------- safe points

function gc_job_end() {
    GcKeptN = 0
    gc_checkpoint()
}

# Register objects and environments created since the previous call.
function gc_register_new(   id, e) {
    for (id = GcScan + 1; id <= NID; id++)
        if (T[id] == "object" || T[id] == "function") GcObj[++GcObjN] = id
    GcScan = NID
    for (e = GcEnvScan + 1; e <= EnvCount; e++) GcEnvL[++GcEnvN] = e
    GcEnvScan = EnvCount
}

function gc_zone_push(protect,   d) {
    d = ++GcZDepth
    if (!(d in GcZGen)) GcZGen[d] = 0
    GcZGen[d]++
    GcZProtect[d] = protect
    return d
}
function gc_zone_promote(v, z, p,    d) {
    if (!v || !isobj(v)) return
    d = GcZO[v]
    if (d > 0 && d < z && d <= GcZDepth && GcZProtect[d] && GcZOG[v] == GcZGen[d]) return
    GcZO[v] = p; GcZOG[v] = GcZGen[p]
}
function gc_zone_pop(z, value,    p) {
    p = z - 1
    if (p < 0) p = 0
    gc_zone_promote(value, z, p)
    gc_zone_promote(EX, z, p)
    GcZProtect[z] = 0
    GcZDepth = p
}
function gc_checkpoint() {
    if (FAULT || GcZProtect[GcZDepth]) return
    gc_register_new()
    if (!GcStress && GcObjN - GcSurv < GcTrig && GcEnvN - GcEnvSurv < GcTrig && GcBufPending <= GcBufTrig) {
        GcLimit = NID + GcStep
        return
    }
    gc_collect()
    GcBufPending = 0
    GcLimit = GcStress ? 0 : NID + GcStep
}

function gc_collect(   i, j, o, e, n) {
    GcEpoch++
    GcWN = 0; GcWkN = 0
    gc_roots()
    gc_drain()
    gc_ephemerons()
    gc_weak_refs()
    gc_registries()
    gc_weak_entries()
    # sweep objects
    j = 0; n = GcObjN
    for (i = 1; i <= n; i++) {
        o = GcObj[i]
        if (GcM[o] == GcEpoch) GcObj[++j] = o
        else gc_free(o)
    }
    for (i = j + 1; i <= n; i++) delete GcObj[i]
    GcObjN = j; GcSurv = j
    # sweep environments
    j = 0; n = GcEnvN
    for (i = 1; i <= n; i++) {
        e = GcEnvL[i]
        if (GcEM[e] == GcEpoch) GcEnvL[++j] = e
        else gc_free_env(e)
    }
    for (i = j + 1; i <= n; i++) delete GcEnvL[i]
    GcEnvN = j; GcEnvSurv = j
    GcTrig = GcObjN > GcStep ? GcObjN : GcStep
    GcRuns++
}

# ---------------------------------------------------------------- marking

function gc_push(kind, id) {
    GcWN++; GcWK[GcWN] = kind; GcWV[GcWN] = id
}
# Mark a JS value; objects are queued, completion records are followed in place.
function gc_val(v,   t) {
    if (v == "" || v < 1 || v > NID || v != int(v)) return
    t = T[v]
    if (t == "object" || t == "function") {
        if (GcM[v] != GcEpoch) { GcM[v] = GcEpoch; gc_push("o", v) }
    } else if (t == "completion") {
        if (GcM[v] != GcEpoch) { GcM[v] = GcEpoch; gc_val(AbruptVal[v]) }
    } else if (t == "superref") {
        if (GcM[v] != GcEpoch) { GcM[v] = GcEpoch; gc_val(SupThis[v]); gc_val(SupBase[v]) }
    } else if (t == "rawref") {
        if (GcM[v] != GcEpoch) { GcM[v] = GcEpoch; gc_val(RawBase[v]); gc_val(RawKeyVal[v]); gc_val(RawKeyId[v]) }
    }
}
# Reference base of an operand slot: object, super reference or environment.
function gc_base(r, b) {
    if (r == "prop" || r == "super" || r == "cached") gc_val(b)
    else if (r == "name") gc_env(b)
}
function gc_env(e) {
    if (e && e == int(e) && e <= EnvCount && GcEM[e] != GcEpoch) { GcEM[e] = GcEpoch; gc_push("e", e) }
}
function gc_react(r) {
    if (r && GcRM[r] != GcEpoch) { GcRM[r] = GcEpoch; gc_push("r", r) }
}
function gc_cap(c) {
    if (c && GcCM[c] != GcEpoch) { GcCM[c] = GcEpoch; gc_push("c", c) }
}
function gc_rec(r) {
    if (r && GcQM[r] != GcEpoch) { GcQM[r] = GcEpoch; gc_push("q", r) }
}
# A value that is not a collectible object is always live.
function gc_dead(v) {
    return gc_collectable(v) && GcM[v] != GcEpoch
}

function gc_drain(   k, id) {
    while (GcWN > 0) {
        k = GcWK[GcWN]; id = GcWV[GcWN]; GcWN--
        if (k == "o") gc_trace_obj(id)
        else if (k == "e") gc_trace_env(id)
        else if (k == "r") gc_trace_react(id)
        else if (k == "c") gc_trace_cap(id)
        else gc_trace_rec(id)
    }
}

function gc_roots(   i, f, h, k, r, p, q, j, d, o, e) {
    for (i = 1; i <= GcObjN; i++) {
        o = GcObj[i]; d = GcZO[o]
        if (d > 0 && d <= GcZDepth && GcZProtect[d] && GcZOG[o] == GcZGen[d] && GcM[o] != GcEpoch) {
            GcM[o] = GcEpoch; gc_push("o", o)
        }
    }
    for (i = 1; i <= GcEnvN; i++) {
        e = GcEnvL[i]; d = GcZE[e]
        if (d > 0 && d <= GcZDepth && GcZProtect[d] && GcZEG[e] == GcZGen[d] && GcEM[e] != GcEpoch) {
            GcEM[e] = GcEpoch; gc_push("e", e)
        }
    }
    gc_val(EX)
    for (i = 1; i <= SP; i++) {
        gc_val(S[i]); gc_base(Ref[i], Base[i])
    }
    for (f = 1; f <= FP; f++) {
        gc_env(Env[f]); gc_val(Receiver[f]); gc_val(Target[f]); gc_val(Completion[f])
        gc_val(AsyncResult[f]); gc_val(CurrentFn[f]); gc_val(Pending[f]); gc_val(RunningGen[f])
        for (h = 1; h <= Handlers[f]; h++) gc_env(CatchEnv[f, h])
        if (f in EvalFn) { gc_val(EvalFn[f]); gc_val(EvalNT[f]) }
    }
    gc_priv_index()
    for (k in I) gc_val(I[k])
    for (r = 1; r <= RealmCount; r++) {
        gc_val(Global[r]); gc_val(HostObject[r]); gc_env(RootEnv[r])
    }
    for (k in SeqObjToString) gc_val(SeqObjToString[k])
    for (k in ModuleEnv) gc_env(ModuleEnv[k])
    for (k in Namespace) gc_val(Namespace[k])
    for (k in DeferNS) gc_val(DeferNS[k])
    for (k in ModuleValue) gc_val(ModuleValue[k])
    for (k in ModuleEvalP) gc_val(ModuleEvalP[k])
    for (k in ModuleErr) gc_val(ModuleErr[k])
    for (k in ModuleFail) gc_val(ModuleFail[k])
    for (k in ModMeta) gc_val(ModMeta[k])
    for (k in ItTpl) gc_val(ItTpl[k])
    # Disposal stacks are plain integers held by scopes and suspended activations; all of
    # them are roots (a disposed stack is empty).
    for (i = 1; i <= DspCapN; i++) dispose_trace(i)
    for (i = 1; i <= GcKeptN; i++) gc_val(GcKept[i])
    for (j = PromiseJobHead + 1; j <= PromiseJobTail; j++) {
        p = PromiseJobKind[j]
        if (p == 1) { gc_react(PromiseJobA[j]); gc_val(PromiseJobC[j]) }
        else if (p == 2) { gc_val(PromiseJobA[j]); gc_val(PromiseJobB[j]); gc_val(PromiseJobC[j]) }
        else { gc_val(PromiseJobA[j]); gc_val(PromiseJobB[j]); gc_val(PromiseJobC[j]); gc_val(PromiseJobD[j]) }
    }
}

function gc_trace_env(e,   i, n, k) {
    gc_env(Outer[e])
    # Reads of absent AWK slots create empty entries. Only trace actual IDs:
    # gawk 5.2 can corrupt the empty slot when passed as a function argument.
    if (WithObj[e]) gc_val(WithObj[e])
    if (EnvGlobal[e]) gc_val(EnvGlobal[e])
    n = EnvN[e]
    for (i = 1; i <= n; i++) {
        k = EnvKey[e, i]
        if (((e, k) in Binding) && Binding[e, k] == "import") gc_env(AliasEnv[e, k])
        else gc_val(Cell[e, k])
    }
    if (Resources[e]) dispose_trace(Resources[e])
    if (ActualN[e]) {
        n = ActualN[e]
        for (i = 1; i <= n; i++) gc_val(Actual[e, i])
    }
}

function gc_trace_react(r) {
    if (r in PromiseYes) gc_val(PromiseYes[r])
    if (r in PromiseNo) gc_val(PromiseNo[r])
    if (r in PromiseReactionCap) gc_cap(PromiseReactionCap[r])
}
function gc_trace_cap(c) {
    gc_val(PromiseCapP[c]); gc_val(PromiseCapRes[c]); gc_val(PromiseCapRej[c])
}
function gc_trace_rec(q,   i, n) {
    gc_cap(PromiseRecCap[q])
    n = PromiseCount[q]
    for (i = 0; i < n; i++) gc_val(PromiseVal[q, i])
}

function gc_trace_obj(o,   i, n, k, kd, c, st) {
    gc_val(Proto[o])
    n = ObN[o]
    for (i = 1; i <= n; i++) {
        k = ObK[o, i]
        if (!k) continue
        if ((o, k) in Prop) gc_val(Prop[o, k])
        if ((o, k) in Getter) gc_val(Getter[o, k])
        if ((o, k) in Setter) gc_val(Setter[o, k])
    }
    if (o in PTarget) { gc_val(PTarget[o]); gc_val(PHandler[o]) }
    if ((o in GcPvE) && GcPvE[o] == GcEpoch) gc_trace_private(o)
    if (T[o] == "function") gc_trace_fn(o)
    if (o in PromiseState) {
        gc_val(PromiseResult[o])
        n = PromiseRN[o]
        for (i = 1; i <= n; i++) gc_react(PromiseR[o, i])
    }
    if (o in SaveUnit) {
        st = (o in PromiseState) ? PromiseState[o] : ""
        if (st == "" || st == "pending" || ((o in GenState) && GenState[o] != "done")) gc_trace_saved(o)
    }
    if (o in IterObj) { gc_val(IterObj[o]); gc_val(IterNext[o]) }
    if (o in ForCur) { gc_val(ForCur[o]); gc_val(ForKeys[o]) }
    if (o in SeqIT) gc_val(SeqIT[o])
    if (o in ArgEnv) gc_env(ArgEnv[o])
    if (o in GenTail) {
        n = GenTail[o]
        for (i = GenHead[o] + 1; i <= n; i++) { gc_val(GenPromise[o, i]); gc_val(GenValue[o, i]) }
    }
    if (o in RxItR) gc_val(RxItR[o])
    if (o in TaBuf) gc_val(TaBuf[o])
    if (o in DvBuf) gc_val(DvBuf[o])
    extra_trace(o)
    if (o in GcFRCb) {
        gc_val(GcFRCb[o]); n = GcFRCn[o]
        for (i = 1; i <= n; i++) { c = GcFRC[o, i]; if (c) gc_val(GcCH[c]) }
    }
    n = col_slots(o)
    if (n > 0) {
        if (col_weak(o)) GcWk[++GcWkN] = o
        else for (i = 1; i <= n; i++) gc_val(col_slot(o, i))
    }
}

function gc_trace_fn(f,   i, n) {
    if (f in Captured) gc_env(Captured[f])
    if (f in ArrowThis) gc_val(ArrowThis[f])
    if ((f in HomeObject) && HomeObject[f] != "") gc_val(HomeObject[f])
    if (f in ArrowOuter) { gc_val(ArrowOuter[f]); gc_val(ArrowTarget[f]) }
    if (f in ClsDef) gc_trace_class(f)
    if (Kind[f] == "Bound") {
        gc_val(BoundFn[f]); gc_val(BoundThis[f]); n = BoundCount[f]
        for (i = 1; i <= n; i++) gc_val(BoundArg[f, i])
    }
    if (f in ResumeFor) gc_val(ResumeFor[f])
    if (f in GenReturning) gc_val(GenReturning[f])
    if (f in ModuleGetterEnv) gc_env(ModuleGetterEnv[f])
    if (f in ObRevokes) gc_val(ObRevokes[f])
    if (f in PromiseFnP) gc_val(PromiseFnP[f])
    if (f in PromiseExecCap) gc_cap(PromiseExecCap[f])
    if (f in PromiseElRec) gc_rec(PromiseElRec[f])
    if (f in PromiseFinFn) { gc_val(PromiseFinFn[f]); gc_val(PromiseFinC[f]) }
    if (f in PromiseThunkValue) gc_val(PromiseThunkValue[f])
}

# Class constructor: instance/static element initializers and private methods.
function gc_trace_class(f,   i, n, pn) {
    n = ClsIN[f]
    for (i = 1; i <= n; i++) { gc_val(ClsIK[f, i]); gc_val(ClsII[f, i]) }
    n = ClsSN[f]
    for (i = 1; i <= n; i++) { gc_val(ClsSK[f, i]); gc_val(ClsSI[f, i]) }
    n = ClsPN[f]
    for (i = 1; i <= n; i++) {
        pn = ClsPL[f, i]
        if ((f, pn, "m") in ClsPF) gc_val(ClsPF[f, pn, "m"])
        if ((f, pn, "g") in ClsPF) gc_val(ClsPF[f, pn, "g"])
        if ((f, pn, "s") in ClsPF) gc_val(ClsPF[f, pn, "s"])
    }
}

# Private elements are keyed (object,name) without a per-object list: index them once per
# collection as GcPvN[o] / GcPvK[o,i] (valid when GcPvE[o]==GcEpoch).
function gc_priv_index(   k, a, o, n) {
    for (k in PrivK) {
        split(k, a, SUBSEP); o = a[1]
        if (GcPvE[o] != GcEpoch) { GcPvE[o] = GcEpoch; GcPvN[o] = 0 }
        n = ++GcPvN[o]; GcPvK[o, n] = a[2]
    }
}
function gc_trace_private(o,   i, n, pn) {
    n = GcPvN[o]
    for (i = 1; i <= n; i++) {
        pn = GcPvK[o, i]
        if ((o, pn) in PrivV) gc_val(PrivV[o, pn])
        if ((o, pn) in PrivG) gc_val(PrivG[o, pn])
        if ((o, pn) in PrivS) gc_val(PrivS[o, pn])
    }
}

# A suspended await/yield activation: see save_activation() in vm.awk.
function gc_trace_saved(p,   h, j, n) {
    gc_env(SaveEnv[p]); gc_val(SaveThis[p]); gc_val(SaveFn[p]); gc_val(SavePending[p])
    for (h = 1; h <= SaveH[p]; h++) gc_env(SaveCatchEnv[p, h])
    n = SaveN[p]
    for (j = 1; j <= n; j++) {
        gc_val(SaveVal[p, j]); gc_base(SaveRef[p, j], SaveBase[p, j])
    }
}

# ---------------------------------------------------------------- weak processing

# Ephemerons: trace a WeakMap/WeakSet value once its key is live, to a fixed point.
function gc_ephemerons(   changed, i, m, n, j, k, v) {
    do {
        changed = 0
        for (i = 1; i <= GcWkN; i++) {
            m = GcWk[i]; n = int(col_slots(m) / 2)
            for (j = 1; j <= n; j++) {
                if (GcEph[m, j] == GcEpoch) continue
                k = col_slot(m, 2 * j - 1)
                if (!k) { GcEph[m, j] = GcEpoch; continue }
                if (gc_dead(k)) continue
                GcEph[m, j] = GcEpoch
                v = col_slot(m, 2 * j)
                if (v) { gc_val(v); changed = 1 }
            }
        }
        if (GcWN > 0) { gc_drain(); changed = 1 }
    } while (changed)
}

function gc_weak_refs(   i, j, w, t) {
    j = 0
    for (i = 1; i <= GcWRN; i++) {
        w = GcWRL[i]
        if (GcM[w] != GcEpoch) { delete GcWRT[w]; continue }
        t = GcWRT[w]
        if (t && gc_dead(t)) GcWRT[w] = 0
        GcWRL[++j] = w
    }
    for (i = j + 1; i <= GcWRN; i++) delete GcWRL[i]
    GcWRN = j
}

# Dead targets fire the cell's cleanup; dead tokens can no longer unregister.
function gc_registries(   i, j, f, k, c, m, n) {
    j = 0
    for (i = 1; i <= GcFRN; i++) {
        f = GcFRL[i]
        n = GcFRCn[f]
        if (GcM[f] != GcEpoch) {
            for (k = 1; k <= n; k++) { c = GcFRC[f, k]; if (c) gc_cell_free(c); delete GcFRC[f, k] }
            delete GcFRCn[f]; delete GcFRCb[f]
            continue
        }
        GcFRL[++j] = f
        m = 0
        for (k = 1; k <= n; k++) {
            c = GcFRC[f, k]
            if (!c) continue
            if (gc_dead(GcCT[c])) {
                job_enqueue_call(GcFRCb[f], U, 1, GcCH[c])
                gc_cell_free(c)
                continue
            }
            if (GcCK[c] && gc_dead(GcCK[c])) GcCK[c] = 0
            GcFRC[f, ++m] = c
        }
        for (k = m + 1; k <= n; k++) delete GcFRC[f, k]
        GcFRCn[f] = m
    }
    for (i = j + 1; i <= GcFRN; i++) delete GcFRL[i]
    GcFRN = j
}

function gc_weak_entries(   i, m, n, j, k) {
    for (i = 1; i <= GcWkN; i++) {
        m = GcWk[i]; n = int(col_slots(m) / 2)
        for (j = 1; j <= n; j++) {
            k = col_slot(m, 2 * j - 1)
            if (k && gc_dead(k)) col_drop(m, j)
        }
    }
}

# ---------------------------------------------------------------- sweeping

function gc_free(o,   i, n, k, kd) {
    kd = Kind[o]
    if (kd == "Error") delete ErrorStack[o]
    n = ObN[o]
    for (i = 1; i <= n; i++) {
        k = ObK[o, i]
        if (k) {
            delete Attr[o, k]; delete Prop[o, k]; delete Getter[o, k]; delete Setter[o, k]
            delete ObPos[o, k]
        }
        delete ObK[o, i]
    }
    ObN[o] = 0; delete ObDead[o]; delete ObHasIx[o]; delete ALen[o]; delete ALRO[o]
    delete Box[o]; delete FrozenExt[o]; delete ObImm[o]
    if (kd == "Map" || kd == "Set" || kd == "WeakMap" || kd == "WeakSet") {
        n = int(col_slots(o) / 2)
        for (i = 1; i <= n; i++) col_drop(o, i)
    }
    if (o in PromiseState) {
        n = PromiseRN[o]
        for (i = 1; i <= n; i++) delete PromiseR[o, i]
        delete PromiseState[o]; delete PromiseResult[o]; delete PromiseRN[o]
    }
    if (o in SaveUnit) gc_free_saved(o)
    if ((o in GcPvE) && GcPvE[o] == GcEpoch) {
        for (i = 1; i <= GcPvN[o]; i++) {
            k = GcPvK[o, i]
            delete PrivK[o, k]; delete PrivV[o, k]; delete PrivG[o, k]; delete PrivS[o, k]
        }
        delete GcPvE[o]
    }
    delete DateV[o]
    delete PTarget[o]; delete PHandler[o]; delete PCtor[o]
    delete Captured[o]; delete ArrowThis[o]; delete ArrowOuter[o]; delete ArrowTarget[o]
    delete HomeObject[o]; delete Code[o]; delete Native[o]; delete BoundFn[o]
    delete GenReturning[o]; delete GenReceived[o]
    delete GcWRT[o]; delete GcZO[o]; delete GcZOG[o]
    if (o in BufD) {
        if (BufD[o]) buffer_free_block(BufD[o])
        delete BufD[o]; delete BufL[o]; delete BufMax[o]; delete BufDet[o]
        delete BufSh[o]; delete BufIm[o]
    }
    if (o in TaBuf) {
        delete TaBuf[o]; delete TaOff[o]; delete TaLen[o]; delete TaKind[o]
        delete TaSz[o]; delete TaCd[o]; delete TaBig[o]
    }
    if (o in DvBuf) { delete DvBuf[o]; delete DvOff[o]; delete DvLen[o] }
    Proto[o] = NIL; Kind[o] = "Collected"
    if (kd == "Date") DateFree[++DateFreeN] = o
}

function gc_free_saved(p,   h, j) {
    for (h = 1; h <= SaveH[p]; h++) { delete SaveCatch[p, h]; delete SaveFinal[p, h]; delete SaveCatchSP[p, h]; delete SaveCatchEnv[p, h] }
    for (j = 1; j <= SaveN[p]; j++) { delete SaveVal[p, j]; delete SaveRef[p, j]; delete SaveBase[p, j] }
    delete SaveUnit[p]; delete SaveEnv[p]; delete SaveThis[p]; delete SaveFn[p]; delete SavePending[p]
    delete SavePC[p]; delete SaveH[p]; delete SaveN[p]
}

function gc_free_env(e,   i, n, k) {
    n = EnvN[e]
    for (i = 1; i <= n; i++) {
        k = EnvKey[e, i]
        delete Cell[e, k]; delete Binding[e, k]; delete AliasEnv[e, k]; delete AliasName[e, k]
        delete Deletable[e, k]; delete EnvKey[e, i]; delete Mapped[e, k]
    }
    n = ActualN[e]
    for (i = 1; i <= n; i++) delete Actual[e, i]
    delete EnvN[e]; delete ActualN[e]; delete Resources[e]; delete Outer[e]; delete WithObj[e]; delete EnvGlobal[e]
    delete VarScope[e]; delete Disposing[e]; delete DisposeRejected[e]
    delete GcZE[e]; delete GcZEG[e]
}
# Explicit resource management (DisposableStack, AsyncDisposableStack, SuppressedError,
# `using` / `await using` disposal) and ShadowRealm.
#
# Integration points (called by builtins.awk / vm.awk):
#   extra_init()                           install the four globals in the current realm R
#   extra_call(name,self,argc,base,nt)     builtin dispatch; 0 when `name` is not ours
#   extra_async_iterator(proto)            install %AsyncIteratorPrototype%[@@asyncDispose]
#   extra_trace(o), dispose_trace(stack)   tracing-collector edges (see the end of this file)
#
# Disposal helper for `using` / `await using` (a "stack" is a DisposeCapability, a plain integer):
#   dispose_new()                          fresh empty stack, one per scope
#   dispose_add(stack,value,hint)          AddDisposableResource; hint "sync" or "async";
#                                          1 on success, 0 with EX set (TypeError)
#   dispose_start(stack,throwing,err)      DisposeResources(stack, completion); `throwing` selects a
#                                          throw completion carrying `err`. EX must be 0 on entry.
#                                          Returns 1 when the caller must Await dispose_awaiting(stack)
#                                          and then call dispose_continue; 0 when finished.
#   dispose_awaiting(stack)                the value to Await
#   dispose_continue(stack,rejected,v)     resume with the Await outcome; same return convention
#   On a 0 return EX holds the resulting error (a throw completion) or is 0 (normal completion).
#   Stacks holding only "sync" resources never return 1.
# Private state is prefixed Dsp*/Shr*, private functions dsp_*/shr_*.

function extra_init(   c,p,f,a) {
    c=ctor("SuppressedError",3); p=I[R,"SuppressedError.prototype"]
    Proto[c]=I[R,"Error"]; Proto[p]=I[R,"Error.prototype"]
    define(p,str("name"),str("SuppressedError"),"wc"); define(p,str("message"),str(""),"wc")
    for (a=0;a<2;a++) {
        p=a ? "AsyncDisposableStack" : "DisposableStack"
        ctor(p,0); c=I[R,p ".prototype"]
        method(c,"adopt",p ".adopt",2); method(c,"defer",p ".defer",1)
        method(c,"move",p ".move",0); method(c,"use",p ".use",1)
        accessor(c,str("disposed"),native(p ".disposed","get disposed",0),U,"c")
        if (a) f=method(c,"disposeAsync",p ".disposeAsync",0)
        else f=method(c,"dispose",p ".dispose",0)
        define(c,a ? W["asyncDispose"] : W["dispose"],f,"wc")
        define(c,W["toStringTag"],str(p),"c")
    }
    c=ctor("ShadowRealm",0); p=I[R,"ShadowRealm.prototype"]
    method(p,"evaluate","ShadowRealm.evaluate",1); method(p,"importValue","ShadowRealm.importValue",2)
    define(p,W["toStringTag"],str("ShadowRealm"),"c")
}

function extra_call(name,self,argc,base,nt,   x,y) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="SuppressedError") return dsp_suppressed(x,y,arg(base,argc,3),nt)
    if (name ~ /^(Async)?DisposableStack(\.|$)/) return dsp_stack(name,self,x,y,nt)
    if (name=="AsyncIterator.asyncDispose") return dsp_iter_dispose(self)
    if (name=="AsyncIterator.unwrap") return U
    if (name=="Dispose.resume" || name=="Dispose.reject") return dsp_resume(ActiveFn,x,name=="Dispose.reject")
    if (name ~ /^ShadowRealm(\.|$)/) return shr_call(name,self,argc,base,nt)
    return 0
}

# ---- DisposeCapability records ----

function dispose_new(   c) {
    c=++DspCapN; DspN[c]=0; DspI[c]=0
    return c
}
function dsp_push(c,v,hint,m,mode,   i) {
    i=++DspN[c]
    DspVal[c,i]=v; DspHint[c,i]=hint; DspMeth[c,i]=m; DspMode[c,i]=mode; DspRealm[c,i]=R
}
# GetMethod(V,key): 0 when undefined/null; TypeError when present but not callable.
function dsp_method(v,key,   f) {
    f=get(v,key)
    if (EX || FAULT) return 0
    if (f==U || f==NIL) return 0
    if (!callable(f)) { fail("TypeError","dispose method is not callable"); return 0 }
    return f
}
# AddDisposableResource without an explicit method. A synchronous-hint null/undefined is ignored;
# an asynchronous one is recorded so that disposal still performs an Await.
function dispose_add(c,v,hint,   m,mode) {
    if (v==U || v==NIL) {
        if (hint!="sync") dsp_push(c,U,hint,0,"call")
        return 1
    }
    if (!isobj(v)) { fail("TypeError","resource is not an object"); return 0 }
    mode="call"
    m=dsp_method(v,hint=="async" ? W["asyncDispose"] : W["dispose"])
    if (EX || FAULT) return 0
    if (!m && hint=="async") {
        m=dsp_method(v,W["dispose"])
        if (EX || FAULT) return 0
        mode="wrap"
    }
    if (!m) { fail("TypeError","resource is not disposable"); return 0 }
    dsp_push(c,v,hint,m,mode)
    return 1
}

# DisposeResources, run until the next Await. Resource i is only consumed once its own step
# has begun, so resuming after a barrier Await re-enters the same iteration.
function dsp_run(c,   i,hint,m,mode,v,r,e,p,oldr) {
    while (DspI[c]>0) {
        i=DspI[c]; hint=DspHint[c,i]
        if (hint=="sync" && DspNeed[c] && !DspHad[c]) {
            DspNeed[c]=0; DspPhase[c]="barrier"; DspAwait[c]=U
            return 1
        }
        DspI[c]=i-1
        m=DspMeth[c,i]; v=DspVal[c,i]; mode=DspMode[c,i]
        if (!m) { DspNeed[c]=1; continue }
        if (mode=="adopt") r=invoke(m,U,1,v)
        else r=invoke(m,v,0)
        if (FAULT) return 0
        if (mode=="wrap") {
            # Synchronous @@dispose behind an await using: its outcome is delivered as a promise.
            e=EX; EX=0
            oldr=R; R=DspRealm[c,i]; p=promise_new(); R=oldr
            promise_settle(p,e!=0,e ? e : U)
            r=p
        }
        if (EX) { e=EX; EX=0; dsp_throw(c,e); continue }
        if (hint=="async") {
            DspPhase[c]="method"; DspAwait[c]=r
            return 1
        }
    }
    if (DspNeed[c] && !DspHad[c]) {
        DspNeed[c]=0; DspPhase[c]="final"; DspAwait[c]=U
        return 1
    }
    for (i=1;i<=DspN[c];i++) {
        delete DspVal[c,i]; delete DspHint[c,i]; delete DspMeth[c,i]
        delete DspMode[c,i]; delete DspRealm[c,i]
    }
    DspN[c]=0
    if (DspThrow[c]) EX=DspErr[c]
    return 0
}
# Fold a new error into the pending completion, wrapping an existing one in a SuppressedError.
function dsp_throw(c,err,   e) {
    if (!DspThrow[c]) { DspThrow[c]=1; DspErr[c]=err; return }
    e=js_error("SuppressedError",U)
    define(e,str("error"),err,"wc"); define(e,str("suppressed"),DspErr[c],"wc")
    DspErr[c]=e
}
function dispose_start(c,throwing,err) {
    DspI[c]=DspN[c]; DspNeed[c]=0; DspHad[c]=0
    DspThrow[c]=throwing ? 1 : 0; DspErr[c]=throwing ? err : U
    return dsp_run(c)
}
function dispose_awaiting(c) { return DspAwait[c] }
function dispose_continue(c,rejected,v) {
    if (DspPhase[c]=="method") {
        DspHad[c]=1
        if (rejected) dsp_throw(c,v)
    }
    return dsp_run(c)
}

# ---- %AsyncIteratorPrototype%[@@asyncDispose] ----

function extra_async_iterator(proto) {
    define(proto,W["asyncDispose"],native("AsyncIterator.asyncDispose","[Symbol.asyncDispose]",0),"wc")
}
function dsp_iter_dispose(self,   p,m,r,w,e) {
    p=promise_new()
    m=get(self,str("return"))
    if (!EX && !FAULT && m!=U && m!=NIL && !callable(m)) fail("TypeError","return is not callable")
    if (!EX && !FAULT && (m==U || m==NIL)) { promise_settle(p,0,U); return p }
    if (!EX && !FAULT) r=invoke(m,self,0)
    if (!EX && !FAULT) {
        w=promise_resolve(r)
        if (w) return promise_then(w,native("AsyncIterator.unwrap","",0),0)
    }
    if (FAULT) return U
    e=EX; EX=0
    promise_settle(p,1,e)
    return p
}

# ---- SuppressedError ----

function dsp_suppressed(err,sup,msg,nt,   o,m) {
    if (!nt) nt=ActiveFn
    o=ordinary_proto(nt,"SuppressedError.prototype")
    if (EX || FAULT) return U
    o=obj(o,"Error")
    if (msg!=U) {
        m=tostr(msg)
        if (EX || FAULT) return U
        define(o,str("message"),m,"wc")
    }
    define(o,str("error"),err,"wc"); define(o,str("suppressed"),sup,"wc")
    return o
}

# ---- DisposableStack / AsyncDisposableStack ----

function dsp_stack_new(async,nt,   o) {
    o=async ? "AsyncDisposableStack" : "DisposableStack"
    if (!nt) return fail("TypeError",o " constructor requires 'new'")
    o=ordinary_proto(nt,o ".prototype")
    if (EX || FAULT) return U
    return dsp_stack_alloc(async,o)
}
function dsp_stack_alloc(async,proto,   o) {
    o=obj(proto,"Object")
    DspBrand[o]=async ? "async" : "sync"; DspDone[o]=0; DspCap[o]=dispose_new()
    return o
}
function dsp_stack(name,self,x,y,nt,   async,op,hint,c,o) {
    async=(substr(name,1,5)=="Async")
    op=substr(name,index(name,"Stack")+6)
    hint=async ? "async" : "sync"
    if (op=="") return dsp_stack_new(async,nt)
    if (op=="disposeAsync") return dsp_dispose_async(self)
    if (DspBrand[self]!=hint) return fail("TypeError","incompatible receiver")
    if (op=="disposed") return bool(DspDone[self])
    if (op=="dispose") {
        if (DspDone[self]) return U
        DspDone[self]=1
        dispose_start(DspCap[self],0,U)
        return U
    }
    if (DspDone[self]) return fail("ReferenceError","stack is already disposed")
    c=DspCap[self]
    if (op=="use") return dispose_add(c,x,hint) ? x : U
    if (op=="adopt") {
        if (!callable(y)) return fail("TypeError","onDispose is not callable")
        dsp_push(c,x,hint,y,"adopt")
        return x
    }
    if (op=="defer") {
        if (!callable(x)) return fail("TypeError","onDispose is not callable")
        dsp_push(c,U,hint,x,"call")
        return U
    }
    if (op=="move") {
        o=dsp_stack_alloc(async,I[R,(async ? "AsyncDisposableStack" : "DisposableStack") ".prototype"])
        DspCap[o]=c; DspCap[self]=dispose_new(); DspDone[self]=1
        return o
    }
    return 0
}
function dsp_dispose_async(self,   p,c) {
    p=promise_new()
    if (DspBrand[self]!="async") {
        promise_settle(p,1,js_error("TypeError",str("incompatible receiver")))
        return p
    }
    if (DspDone[self]) { promise_settle(p,0,U); return p }
    DspDone[self]=1; c=DspCap[self]; DspPromise[c]=p
    dsp_pump(c,dispose_start(c,0,U))
    return p
}
# Drive an asynchronous disposal: each Await is a PromiseResolve plus a reaction on the job queue.
function dsp_pump(c,r,   pr,e,yes,no,p) {
    while (r) {
        pr=promise_resolve(DspAwait[c])
        if (FAULT) return
        if (pr) {
            yes=native("Dispose.resume","",1); no=native("Dispose.reject","",1)
            DspFn[yes]=DspFn[no]=c
            promise_then(pr,yes,no)
            return
        }
        e=EX; EX=0
        r=dispose_continue(c,1,e)
    }
    if (FAULT) return
    p=DspPromise[c]
    if (EX) { e=EX; EX=0; promise_settle(p,1,e) }
    else promise_settle(p,0,U)
}
function dsp_resume(f,v,rejected,   c) {
    c=DspFn[f]
    dsp_pump(c,dispose_continue(c,rejected,v))
    return U
}

# ---- ShadowRealm ----

function shr_call(name,self,argc,base,nt,   x,y) {
    x=arg(base,argc,1); y=arg(base,argc,2)
    if (name=="ShadowRealm") return shr_new(nt)
    if (name=="ShadowRealm.wrapped") return shr_invoke(ActiveFn,self,argc,base)
    if (name=="ShadowRealm.exportGetter") return shr_export(ActiveFn,x)
    if (name=="ShadowRealm.importError") return fail("TypeError","importValue failed")
    if (!(self in ShrRealm)) return fail("TypeError","not a ShadowRealm")
    if (name=="ShadowRealm.evaluate") {
        if (T[x]!="string") return fail("TypeError","evaluate requires a string")
        return shr_eval(x,ShrRealm[self])
    }
    if (name=="ShadowRealm.importValue") {
        x=tostr(x)
        if (EX || FAULT) return U
        if (T[y]!="string") return fail("TypeError","export name must be a string")
        return shr_import(x,y,ShrRealm[self])
    }
    return 0
}
function shr_new(nt,   proto,o,ren) {
    if (!nt) return fail("TypeError","ShadowRealm constructor requires 'new'")
    proto=ordinary_proto(nt,"ShadowRealm.prototype")
    if (EX || FAULT) return U
    o=obj(proto,"Object")
    ren=js_realm(R)
    if (EX || FAULT) return U
    ShrRealm[o]=ren
    return o
}
# GetFunctionRealm; 0 with a TypeError for a revoked proxy.
function shr_fnrealm(f) {
    if (BoundFn[f]) return shr_fnrealm(BoundFn[f])
    if (Kind[f]=="Proxy") {
        if (!PHandler[f] || PHandler[f]==NIL) { fail("TypeError","proxy has been revoked"); return 0 }
        return shr_fnrealm(PTarget[f])
    }
    return FnRealm[f] ? FnRealm[f] : R
}
# GetWrappedValue
function shr_wrap(ren,v) {
    if (!isobj(v)) return v
    if (!callable(v)) return fail("TypeError","object cannot cross the ShadowRealm boundary")
    return shr_wrapfn(ren,v)
}
# WrappedFunctionCreate with CopyNameAndLength; any abrupt completion becomes a TypeError.
function shr_wrapfn(ren,tgt,   hl,len,tl,n,nm,oldr,f) {
    len=num(0)
    hl=own(tgt,str("length"))
    if (!EX && !FAULT && hl) {
        tl=get(tgt,str("length"))
        if (!EX && !FAULT && T[tl]=="number") {
            if (same(tl,PINF)) len=PINF
            else if (!same(tl,NINF) && !same(tl,NAN)) {
                n=N[tl]; n=n<0 ? -int(-n) : int(n)
                if (n>0) len=num(n)
            }
        }
    }
    if (!EX && !FAULT) {
        nm=get(tgt,str("name"))
        if (!EX && !FAULT && T[nm]!="string") nm=str("")
    }
    if (FAULT) return U
    if (EX) { EX=0; return fail("TypeError","cannot wrap function") }
    oldr=R; R=ren
    f=func_obj("",0)
    R=oldr
    define(f,str("length"),len,"c"); define(f,str("name"),nm,"c")
    Native[f]="ShadowRealm.wrapped"; ShrTarget[f]=tgt
    return f
}
# [[Call]] of a wrapped function: arguments and `this` cross into the target's realm, the result
# and any failure cross back into the wrapper's realm.
function shr_invoke(f,self,argc,base,   tgt,tren,b,i,w,v) {
    tgt=ShrTarget[f]
    tren=shr_fnrealm(tgt)
    if (!tren) return U
    b=SP
    for (i=1;i<=argc;i++) {
        w=shr_wrap(tren,S[base+i])
        if (EX || FAULT) { SP=b; return U }
        push(w)
    }
    w=shr_wrap(tren,self)
    if (EX || FAULT) { SP=b; return U }
    v=vm_apply(tgt,w,b,argc,0); SP=b
    if (FAULT) return U
    if (EX) { EX=0; return fail("TypeError","wrapped function threw") }
    return shr_wrap(FnRealm[f],v)
}

# PerformShadowRealmEval. Scripts get EvalDeclarationInstantiation semantics: lexical bindings
# live in a fresh declarative environment, sloppy var/function bindings in the realm's global.
function shr_eval(src,ren,   crealm,u,v) {
    crealm=R
    u=js_parse(text(src),"script",ren)
    R=crealm
    if (EX || FAULT) return U
    if (!u) return unsupported("ShadowRealm parse produced no unit")
    v=shr_exec(u,ren)
    R=crealm
    if (FAULT) return U
    if (EX) { EX=0; return fail("TypeError","ShadowRealm evaluation threw") }
    return shr_wrap(crealm,v)
}
function shr_exec(u,ren,   depth,e,v,oldr) {
    oldr=R; R=ren; depth=FP
    ScriptRoot[SrcId[u]]=u
    e=new_env(RootEnv[ren])
    if (shr_declare(u,e,ren)) {
        frame(u,e,Global[ren],0,SP)
        v=vm_loop(depth)
    } else v=U
    R=oldr
    return v
}
# EvalDeclarationInstantiation with the global as variable environment (sloppy) or the fresh
# declarative environment `e` (strict). `fvar` is Annex B's optional function-in-block var.
function shr_declare(u,e,ren,   i,k,t,root,g,strict,d,fl,lex) {
    root=RootEnv[ren]; g=Global[ren]; strict=Strict[u]
    for (i=1;i<=Decls[u];i++) if (Dkind[u,i]=="let" || Dkind[u,i]=="const") lex[Dname[u,i]]=1
    if (!strict) {
        for (i=1;i<=Decls[u];i++) {
            t=Dkind[u,i]; k=str(Dname[u,i])
            if (t!="var" && t!="function") continue
            if ((root,k) in Binding && (Binding[root,k]=="let" || Binding[root,k]=="const")) {
                fail("SyntaxError","redeclaration of " Dname[u,i]); return 0
            }
            d=own(g,k)
            if (EX || FAULT) return 0
            fl=ObF
            if (d && t=="function" && !index(fl,"c") && (index(fl,"a") || !index(fl,"w") || !index(fl,"e"))) {
                fail("TypeError","cannot declare global function " Dname[u,i]); return 0
            }
            if (!d && FrozenExt[g]) {
                fail("TypeError","cannot declare global " Dname[u,i]); return 0
            }
        }
    }
    for (i=1;i<=Decls[u];i++) {
        t=Dkind[u,i]; k=str(Dname[u,i])
        if (t=="fvar") {
            if (Dname[u,i] in lex || ((root,k) in Binding && (Binding[root,k]=="let" || Binding[root,k]=="const"))) continue
            if (!strict && !own(g,k) && FrozenExt[g]) continue
            t="var"
        }
        if (t=="function") d=closure(Dunit[u,i],e)
        else d=t=="var" ? U : 0
        if (strict || (t!="var" && t!="function")) {
            if (t=="var" && (e,k) in Binding) continue
            bind(e,k,t,d); continue
        }
        if (t=="function") {
            if (!own(g,k) || index(ObF,"c")) define(g,k,d,"wec")
            else put(g,k,d,0)
        } else if (!own(g,k)) define(g,k,U,"wec")
        if (EX || FAULT) return 0
    }
    return 1
}

# ShadowRealmImportValue: dynamic import in the shadow realm of the caller's referrer, then wrap
# the export for the caller. dynamic_import creates its promise in the current realm.
function shr_import(spec,name,ren,   oldr,inner,yes,no) {
    oldr=R; R=ren
    inner=dynamic_import(ScriptRoot[SrcId[Unit[FP]]],spec,0,"")
    R=oldr
    if (FAULT) return U
    yes=native("ShadowRealm.exportGetter","",1); ShrExport[yes]=name
    no=native("ShadowRealm.importError","",1)
    return promise_then(inner,yes,no)
}
function shr_export(f,ns,   k,v) {
    k=ShrExport[f]
    if (!own(ns,k)) return EX ? U : fail("TypeError","module has no export " text(k))
    v=get(ns,k)
    if (EX || FAULT) return U
    return shr_wrap(FnRealm[f],v)
}

# ---- tracing-collector edges ----
# gc_trace_obj(o) must call extra_trace(o) for every live object; the VM must call
# dispose_trace(stack) for every stack held by a live scope or suspended activation.

function extra_trace(o) {
    if (o in DspCap) dispose_trace(DspCap[o])
    if (o in DspFn) dispose_trace(DspFn[o])
    if (o in ShrTarget) gc_val(ShrTarget[o])
}
function dispose_trace(c,   i) {
    for (i=1;i<=DspN[c];i++) { gc_val(DspVal[c,i]); gc_val(DspMeth[c,i]) }
    if (c in DspErr) gc_val(DspErr[c])
    if (c in DspAwait) gc_val(DspAwait[c])
    if (c in DspPromise) gc_val(DspPromise[c])
}
