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
