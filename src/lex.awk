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
