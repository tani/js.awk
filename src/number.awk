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
