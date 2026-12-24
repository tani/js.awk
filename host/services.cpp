// jsawk-host: narrow OS/ICU service helper for js.awk.
//
// Startup: print the absolute request FIFO path and close stdout. Replies go
// to a sibling FIFO (request path + ".reply"), closed after each record:
// mawk fills its entire input buffer or waits for EOF before returning getline.
//   OK<TAB><payload>    or    ERR<TAB><ascii diagnostic>
// Payload kinds: "hexB" = bytes as 2 hex digits each; "hexU" = UTF-16 code
// units as 4 hex digits each (unpaired surrogates allowed); other payloads are
// plain ASCII decimal numbers / words. Input hex is case-insensitive.
//
//   READ  hexB(path)            -> hexB   (empty path = stdin)
//   NOW                         -> wall-clock ms since epoch (decimal, integer)
//   MONO                        -> monotonic ns (decimal)
//   SLEEP ms                    -> (empty)
//   PROP  name cp               -> integer value of ICU property (binary: 0/1)
//   PROPVAL name valueName      -> integer for property value alias
//   PROPNAME name int           -> long alias of property value
//   SCX   cp                    -> space-separated script codes (Script_Extensions)
//   SCASE upper|lower|title|fold cp -> simple case mapping (decimal cp)
//   CASE  upper|lower|fold hexU [locale] -> hexU (full mapping; locale ASCII)
//   NORM  NFC|NFD|NFKC|NFKD hexU -> hexU
//   TZDEFAULT                   -> canonical default zone id (ASCII)
//   TZCANON hexB(id)            -> canonical id (ASCII) or ERR if unknown
//   TZOFF hexB(id) epochMs      -> total UTC offset ms at the instant
//   TZLOCAL hexB(id) localMs    -> "former latter" offsets ms for local time
//   lower|upper hexU -> hexU (locale-independent); normalize form hexU -> hexU
//   collate hexU hexU -> -1|0|1 (root collation, canonical equivalence)
//   QUIT                        -> OK, then exit
// Empty zone id means the process default zone (TZ).
#include <unicode/basictz.h>
#include <unicode/brkiter.h>
#include <unicode/calendar.h>
#include <unicode/coll.h>
#include <unicode/normalizer2.h>
#include <unicode/timezone.h>
#include <unicode/uchar.h>
#include <unicode/uniset.h>
#include <unicode/usetiter.h>
#include <unicode/uscript.h>
#include <unicode/ustring.h>
#include <unicode/uversion.h>

#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#include <map>
#include <memory>
#include <string>
#include <vector>

#include "ucd17.inc"

using std::string;
using std::vector;

static std::map<string, std::pair<uint32_t, uint32_t>> g_ucd_ranges;
static std::map<string, string> g_ucd_strings;
static bool g_ucd_init_done = false;
static void ucd_init() {
  if (g_ucd_init_done) return;
  g_ucd_init_done = true;
  for (const auto &e : ucd_range_entries) g_ucd_ranges[e.key] = {e.off, e.n};
  for (const auto &e : ucd_string_entries) g_ucd_strings[e.key] = e.data;
}
static bool ucd_lookup_ranges(const string &key, string &out, bool hexfmt) {
  ucd_init();
  auto it = g_ucd_ranges.find(key);
  if (it == g_ucd_ranges.end()) return false;
  out.clear();
  uint32_t off = it->second.first, n = it->second.second;
  char buf[40];
  for (uint32_t i = 0; i < n; i++) {
    uint32_t lo = ucd_range_data[2 * (off + i)];
    uint32_t hi = ucd_range_data[2 * (off + i) + 1];
    if (i) out += hexfmt ? ' ' : ',';
    if (hexfmt) {
      snprintf(buf, sizeof buf, "%x-%x", (unsigned)lo, (unsigned)hi);
      out += buf;
    } else {
      snprintf(buf, sizeof buf, "%u-%u", (unsigned)lo, (unsigned)hi);
      out += buf;
    }
  }
  return true;
}
static string hexu(const UChar *u, int32_t n);
static bool ucd_lookup_string(const string &key, string &out) {
  ucd_init();
  auto it = g_ucd_strings.find(key);
  if (it == g_ucd_strings.end()) return false;
  out = it->second;
  return true;
}
static bool ucd_range_has(const char *key, uint32_t cp) {
  ucd_init();
  auto it = g_ucd_ranges.find(key);
  if (it == g_ucd_ranges.end()) return false;
  uint32_t off = it->second.first, lo = 0, hi = it->second.second;
  while (lo < hi) {
    uint32_t mid = lo + (hi - lo) / 2;
    uint32_t a = ucd_range_data[2 * (off + mid)];
    uint32_t b = ucd_range_data[2 * (off + mid) + 1];
    if (cp < a) hi = mid;
    else if (cp > b) lo = mid + 1;
    else return true;
  }
  return false;
}
static const UcdSpecialCase *find_special_case(uint32_t cp) {
  size_t lo = 0, hi = sizeof(ucd_special_case) / sizeof(ucd_special_case[0]);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cp < ucd_special_case[mid].cp) hi = mid;
    else if (cp > ucd_special_case[mid].cp) lo = mid + 1;
    else return &ucd_special_case[mid];
  }
  return nullptr;
}
static const UcdSimpleCase *find_simple_case(uint32_t cp) {
  size_t lo = 0, hi = sizeof(ucd_simple_case) / sizeof(ucd_simple_case[0]);
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    if (cp < ucd_simple_case[mid].cp) hi = mid;
    else if (cp > ucd_simple_case[mid].cp) lo = mid + 1;
    else return &ucd_simple_case[mid];
  }
  return nullptr;
}
static void decode_utf16_cps(const vector<UChar> &in, vector<uint32_t> &out) {
  out.reserve(in.size());
  for (size_t i = 0; i < in.size(); i++) {
    uint32_t u = in[i];
    if (u >= 0xD800 && u < 0xDC00 && i + 1 < in.size() &&
        in[i + 1] >= 0xDC00 && in[i + 1] < 0xE000) {
      out.push_back(0x10000 + ((u - 0xD800) << 10) + (in[i + 1] - 0xDC00));
      i++;
    } else out.push_back(u);
  }
}
static void push_cp(vector<UChar> &out, uint32_t cp) {
  if (cp < 0x10000) out.push_back((UChar)cp);
  else {
    cp -= 0x10000;
    out.push_back((UChar)(0xD800 + (cp >> 10)));
    out.push_back((UChar)(0xDC00 + (cp & 0x3FF)));
  }
}
static bool final_sigma_context(const vector<uint32_t> &cps, size_t idx) {
  bool before = false, after = false;
  for (size_t j = idx; j > 0; j--) {
    uint32_t cp = cps[j - 1];
    if (ucd_range_has("bin:Case_Ignorable", cp)) continue;
    before = ucd_range_has("bin:Cased", cp);
    break;
  }
  for (size_t j = idx + 1; j < cps.size(); j++) {
    uint32_t cp = cps[j];
    if (ucd_range_has("bin:Case_Ignorable", cp)) continue;
    after = ucd_range_has("bin:Cased", cp);
    break;
  }
  return before && !after;
}
static string ucd_case_convert(const vector<UChar> &in, bool upper) {
  vector<uint32_t> cps;
  decode_utf16_cps(in, cps);
  vector<UChar> out;
  out.reserve(in.size() + 8);
  for (size_t i = 0; i < cps.size(); i++) {
    uint32_t cp = cps[i];
    const UcdSpecialCase *sp = find_special_case(cp);
    const UcdSimpleCase *si = sp ? nullptr : find_simple_case(cp);
    if (sp) {
      if (upper) {
        if (sp->nupper) for (uint8_t k = 0; k < sp->nupper; k++) push_cp(out, sp->upper[k]);
        else push_cp(out, cp);
      } else if (sp->final_sigma && !final_sigma_context(cps, i)) {
        const UcdSimpleCase *sf = find_simple_case(cp);
        push_cp(out, sf && sf->lower ? sf->lower : cp);
      } else if (sp->nlower) {
        for (uint8_t k = 0; k < sp->nlower; k++) push_cp(out, sp->lower[k]);
      } else push_cp(out, cp);
    } else if (si) {
      uint32_t m = upper ? si->upper : si->lower;
      push_cp(out, m ? m : cp);
    } else push_cp(out, cp);
  }
  return hexu(out.data(), (int32_t)out.size());
}

static string g_dir, g_fifo, g_reply;

static void cleanup() {
  if (!g_reply.empty()) unlink(g_reply.c_str());
  if (!g_fifo.empty()) unlink(g_fifo.c_str());
  if (!g_dir.empty()) rmdir(g_dir.c_str());
  g_fifo.clear();
  g_dir.clear();
}
static void on_signal(int) {
  // unlink/rmdir are async-signal-safe
  if (!g_reply.empty()) unlink(g_reply.c_str());
  if (!g_fifo.empty()) unlink(g_fifo.c_str());
  if (!g_dir.empty()) rmdir(g_dir.c_str());
  _exit(2);
}

static const char HEXD[] = "0123456789abcdef";
static string hexu(const UChar *u, int32_t n) {
  string o;
  o.reserve((size_t)n * 4);
  for (int32_t i = 0; i < n; i++) {
    o += HEXD[(u[i] >> 12) & 15]; o += HEXD[(u[i] >> 8) & 15];
    o += HEXD[(u[i] >> 4) & 15];  o += HEXD[u[i] & 15];
  }
  return o;
}
static int hv(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}
static bool unhexb(const string &s, string &out) {
  if (s.size() & 1) return false;
  out.clear();
  out.reserve(s.size() / 2);
  for (size_t i = 0; i < s.size(); i += 2) {
    int a = hv(s[i]), b = hv(s[i + 1]);
    if (a < 0 || b < 0) return false;
    out += (char)(a * 16 + b);
  }
  return true;
}
static bool unhexu(const string &s, vector<UChar> &out) {
  if (s.size() & 3) return false;
  out.clear();
  out.reserve(s.size() / 4);
  for (size_t i = 0; i < s.size(); i += 4) {
    int a = hv(s[i]), b = hv(s[i + 1]), c = hv(s[i + 2]), d = hv(s[i + 3]);
    if (a < 0 || b < 0 || c < 0 || d < 0) return false;
    out.push_back((UChar)((a << 12) | (b << 8) | (c << 4) | d));
  }
  return true;
}
static bool parse_ll(const string &s, long long &v) {
  if (s.empty()) return false;
  char *e;
  errno = 0;
  v = strtoll(s.c_str(), &e, 10);
  return !*e && errno == 0;
}

struct Reply {
  bool ok = true;
  string data;
};
static Reply ok(string d = "") { Reply r; r.data = std::move(d); return r; }
static Reply err(const char *m) { Reply r; r.ok = false; r.data = m; return r; }

static Reply do_read(const string &hexpath) {
  string path;
  if (!unhexb(hexpath, path)) return err("bad hex path");
  int fd = 0;
  if (!path.empty()) {
    if (path.find('\0') != string::npos) return err("NUL in path");
    fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return err(strerror(errno));
    struct stat st;
    if (fstat(fd, &st) == 0 && S_ISDIR(st.st_mode)) { close(fd); return err("Is a directory"); }
  }
  string out;
  char buf[1 << 16];
  for (;;) {
    ssize_t n = read(fd, buf, sizeof buf);
    if (n < 0) {
      if (errno == EINTR) continue;
      string m = strerror(errno);
      if (fd) close(fd);
      return err(m.c_str());
    }
    if (n == 0) break;
    // hex-encode straight into the output
    size_t o = out.size();
    out.resize(o + (size_t)n * 2);
    for (ssize_t i = 0; i < n; i++) {
      unsigned char c = (unsigned char)buf[i];
      out[o++] = HEXD[c >> 4];
      out[o++] = HEXD[c & 15];
    }
  }
  if (fd) close(fd);
  return ok(std::move(out));
}

static const char *ascii_err(UErrorCode e) { return u_errorName(e); }

static bool prop_by_name(const string &n, UProperty &p) {
  p = u_getPropertyEnum(n.c_str());
  return p != UCHAR_INVALID_CODE;
}

static Reply do_case(const string &kind, const string &hex, const string &loc) {
  vector<UChar> in;
  if (!unhexu(hex, in)) return err("bad hex utf16");
  if (loc.empty() && (kind == "upper" || kind == "lower"))
    return ok(ucd_case_convert(in, kind == "upper"));
  // ICU treats lone surrogates as ordinary code points; they map to themselves.
  vector<UChar> out(in.size() * 3 + 8);
  for (int pass = 0; pass < 2; pass++) {
    UErrorCode ec = U_ZERO_ERROR;
    int32_t n;
    if (kind == "upper")
      n = u_strToUpper(out.data(), (int32_t)out.size(), in.data(), (int32_t)in.size(), loc.c_str(), &ec);
    else if (kind == "lower")
      n = u_strToLower(out.data(), (int32_t)out.size(), in.data(), (int32_t)in.size(), loc.c_str(), &ec);
    else if (kind == "fold")
      n = u_strFoldCase(out.data(), (int32_t)out.size(), in.data(), (int32_t)in.size(), U_FOLD_CASE_DEFAULT, &ec);
    else return err("bad case kind");
    if (ec == U_BUFFER_OVERFLOW_ERROR && pass == 0) { out.resize((size_t)n + 1); continue; }
    if (U_FAILURE(ec)) return err(ascii_err(ec));
    return ok(hexu(out.data(), n));
  }
  return err("case overflow");
}

static Reply do_norm(const string &form, const string &hex) {
  vector<UChar> in;
  if (!unhexu(hex, in)) return err("bad hex utf16");
  UErrorCode ec = U_ZERO_ERROR;
  const icu::Normalizer2 *n;
  if (form == "NFC") n = icu::Normalizer2::getNFCInstance(ec);
  else if (form == "NFD") n = icu::Normalizer2::getNFDInstance(ec);
  else if (form == "NFKC") n = icu::Normalizer2::getNFKCInstance(ec);
  else if (form == "NFKD") n = icu::Normalizer2::getNFKDInstance(ec);
  else return err("bad normalization form");
  if (U_FAILURE(ec)) return err(ascii_err(ec));
  icu::UnicodeString src(in.data(), (int32_t)in.size()), dst;
  n->normalize(src, dst, ec);
  if (U_FAILURE(ec)) return err(ascii_err(ec));
  return ok(hexu(dst.getBuffer(), dst.length()));
}

static icu::TimeZone *get_zone(const string &hexid, string &why) {
  string id;
  if (!unhexb(hexid, id)) { why = "bad hex id"; return nullptr; }
  icu::TimeZone *z;
  if (id.empty()) z = icu::TimeZone::createDefault();
  else {
    z = icu::TimeZone::createTimeZone(icu::UnicodeString(id.c_str(), -1, US_INV));
    icu::UnicodeString zid;
    z->getID(zid);
    if (zid == icu::UnicodeString("Etc/Unknown", -1, US_INV)) {
      // Only valid if the caller literally asked for it.
      if (id != "Etc/Unknown") { delete z; why = "unknown time zone"; return nullptr; }
    }
  }
  return z;
}

static Reply do_tzcanon(const string &hexid) {
  string id;
  if (!unhexb(hexid, id) || id.empty()) return err("bad id");
  for (char &c : id) {
    if ((unsigned char)c >= 0x80) return err("unknown time zone");
    if (c >= 'A' && c <= 'Z') c += 32;
  }
  // Case-insensitive lookup over every available ID (built lazily, once).
  static std::map<string, string> ids;
  if (ids.empty()) {
    UErrorCode ec = U_ZERO_ERROR;
    std::unique_ptr<icu::StringEnumeration> e(
        icu::TimeZone::createTimeZoneIDEnumeration(UCAL_ZONE_TYPE_ANY, nullptr, nullptr, ec));
    if (U_FAILURE(ec)) return err(ascii_err(ec));
    const char *n;
    while ((n = e->next(nullptr, ec)) != nullptr) {
      string k = n, l = n;
      for (char &c : l) if (c >= 'A' && c <= 'Z') c += 32;
      ids.emplace(l, k);
    }
  }
  auto it = ids.find(id);
  if (it == ids.end()) return err("unknown time zone");
  icu::UnicodeString canon;
  UErrorCode ec = U_ZERO_ERROR;
  icu::TimeZone::getCanonicalID(icu::UnicodeString(it->second.c_str(), -1, US_INV), canon, ec);
  if (U_FAILURE(ec)) return err("unknown time zone");
  string o;
  canon.toUTF8String(o);
  return ok(o);
}


// ---- RegExp support -------------------------------------------------------
static string ranges_str(const icu::UnicodeSet &set) {
  string o;
  for (int32_t i = 0; i < set.getRangeCount(); i++) {
    if (i) o += ',';
    o += std::to_string(set.getRangeStart(i)) + "-" + std::to_string(set.getRangeEnd(i));
  }
  return o;
}
static bool parse_ranges(const string &s, icu::UnicodeSet &set) {
  size_t i = 0;
  while (i < s.size()) {
    size_t j = s.find(',', i);
    if (j == string::npos) j = s.size();
    string t = s.substr(i, j - i);
    size_t d = t.find('-');
    long long lo, hi;
    if (d == string::npos) { if (!parse_ll(t, lo)) return false; hi = lo; }
    else if (!parse_ll(t.substr(0, d), lo) || !parse_ll(t.substr(d + 1), hi)) return false;
    if (lo < 0 || hi > 0x10FFFF || lo > hi) return false;
    set.add((UChar32)lo, (UChar32)hi);
    i = j + 1;
  }
  return true;
}
// Exact (case-sensitive) alias match for a property name.
static bool prop_exact(UProperty p, const string &n) {
  for (int32_t i = 0;; i++) {
    const char *a = u_getPropertyName(p, (UPropertyNameChoice)i);
    if (!a) { if (i > 1) return false; continue; }
    if (n == a) return true;
  }
}
static bool value_exact(UProperty p, int32_t v, const string &n) {
  for (int32_t i = 0;; i++) {
    const char *a = u_getPropertyValueName(p, v, (UPropertyNameChoice)i);
    if (!a) { if (i > 1) return false; continue; }
    if (n == a) return true;
  }
}
static Reply do_rxprop(const string &hn, const string &hv_) {
  string key, out;
  string name, val;
  if (!unhexb(hn, name) || !unhexb(hv_, val)) return err("bad hex");
  if (name == "General_Category" || name == "gc") key = "gc:" + val;
  else if (name == "Script" || name == "sc") key = "sc:" + val;
  else if (name == "Script_Extensions" || name == "scx") key = "scx:" + val;
  else if (val.empty()) key = "bin:" + name;
  else return err("unknown property");
  if (!ucd_lookup_ranges(key, out, false)) return err("unknown property");
  return ok(out);
}
static Reply do_rxprop_icu(const string &hn, const string &hv_) {
  string name, val;
  if (!unhexb(hn, name) || !unhexb(hv_, val)) return err("bad hex");
  UErrorCode ec = U_ZERO_ERROR;
  icu::UnicodeSet set;
  auto gc = [&](const string &v) -> bool {
    int32_t m = u_getPropertyValueEnum(UCHAR_GENERAL_CATEGORY_MASK, v.c_str());
    if (m == UCHAR_INVALID_CODE || !value_exact(UCHAR_GENERAL_CATEGORY_MASK, m, v)) return false;
    set.applyIntPropertyValue(UCHAR_GENERAL_CATEGORY_MASK, m, ec);
    return true;
  };
  UProperty p = u_getPropertyEnum(name.c_str());
  if (p == UCHAR_INVALID_CODE || !prop_exact(p, name)) {
    if (!val.empty()) return err("unknown property");
    if (!gc(name)) return err("unknown property");
  } else if (val.empty()) {
    if (p < UCHAR_BINARY_START || p >= UCHAR_BINARY_LIMIT) {
      if (!gc(name)) return err("not a binary property");
    } else set.applyIntPropertyValue(p, 1, ec);
  } else if (p == UCHAR_GENERAL_CATEGORY_MASK || p == UCHAR_GENERAL_CATEGORY) {
    if (!gc(val)) return err("bad value");
  } else if (p == UCHAR_SCRIPT || p == UCHAR_SCRIPT_EXTENSIONS) {
    int32_t v = u_getPropertyValueEnum(UCHAR_SCRIPT, val.c_str());
    if (v == UCHAR_INVALID_CODE || !value_exact(UCHAR_SCRIPT, v, val)) return err("bad value");
    set.applyIntPropertyValue(p, v, ec);
  } else return err("unsupported property");
  if (U_FAILURE(ec)) return err(ascii_err(ec));
  return ok(ranges_str(set));
}
static Reply do_rxstr(const string &hn) {
  string out;
  string name;
  if (!unhexb(hn, name)) return err("bad hex");
  if (ucd_lookup_string("str:" + name, out)) return ok(out);
  return err("unknown property of strings");
}
static Reply do_rxstr_icu(const string &hn) {
  string name;
  if (!unhexb(hn, name)) return err("bad hex");
  UProperty p;
  if (name == "Basic_Emoji") p = UCHAR_BASIC_EMOJI;
  else if (name == "Emoji_Keycap_Sequence") p = UCHAR_EMOJI_KEYCAP_SEQUENCE;
  else if (name == "RGI_Emoji") p = UCHAR_RGI_EMOJI;
  else if (name == "RGI_Emoji_Flag_Sequence") p = UCHAR_RGI_EMOJI_FLAG_SEQUENCE;
  else if (name == "RGI_Emoji_Modifier_Sequence") p = UCHAR_RGI_EMOJI_MODIFIER_SEQUENCE;
  else if (name == "RGI_Emoji_Tag_Sequence") p = UCHAR_RGI_EMOJI_TAG_SEQUENCE;
  else if (name == "RGI_Emoji_ZWJ_Sequence") p = UCHAR_RGI_EMOJI_ZWJ_SEQUENCE;
  else return err("unknown property of strings");
  UErrorCode ec = U_ZERO_ERROR;
  icu::UnicodeSet set;
  set.applyIntPropertyValue(p, 1, ec);
  if (U_FAILURE(ec)) return err(ascii_err(ec));
  string o;
  icu::UnicodeSetIterator it(set);
  bool first = true;
  while (it.next()) {
    icu::UnicodeString u = it.getString();  // code point or string
    if (!first) o += ',';
    first = false;
    o += hexu(u.getBuffer(), u.length());
  }
  return ok(o);
}
typedef vector<vector<UChar32>> Classes;
static const Classes &closure_classes(int mode) {
  static Classes cls[2];
  static bool built[2];
  Classes &c = cls[mode];
  if (built[mode]) return c;
  built[mode] = true;
  std::map<UChar32, vector<UChar32>> g;
  UChar32 lim = mode ? 0x110000 : 0x10000;
  for (UChar32 ch = 0; ch < lim; ch++) {
    UChar32 k = ch;
    if (mode) k = u_foldCase(ch, U_FOLD_CASE_DEFAULT);
    else {
      UChar in = (UChar)ch, out[8];
      UErrorCode ec = U_ZERO_ERROR;
      int32_t n = u_strToUpper(out, 8, &in, 1, "", &ec);
      if (U_SUCCESS(ec) && n == 1 && !(ch >= 128 && out[0] < 128)) k = out[0];
    }
    if (k != ch || mode == 0) g[k].push_back(ch);
    else g[k].push_back(ch);
  }
  for (auto &kv : g) {
    if (kv.second.size() < 2) continue;
    c.push_back(kv.second);
  }
  return c;
}
static Reply do_rxclose(const string &m, const string &r) {
  if (m != "0" && m != "1") return err("bad mode");
  icu::UnicodeSet set;
  if (!parse_ranges(r, set)) return err("bad ranges");
  int mode = m == "1";
  for (const auto &cl : closure_classes(mode)) {
    bool any = false;
    for (UChar32 ch : cl) if (set.contains(ch)) { any = true; break; }
    if (any) for (UChar32 ch : cl) set.add(ch);
  }
  return ok(ranges_str(set));
}

static Reply handle(const vector<string> &f) {
  const string &v = f[0];
  long long a;
  if (v == "RXPROP") { if (f.size() != 3) return err("arity"); return do_rxprop(f[1], f[2]); }
  if (v == "RXSTR") { if (f.size() != 2) return err("arity"); return do_rxstr(f[1]); }
  if (v == "RXCLOSE") { if (f.size() != 3) return err("arity"); return do_rxclose(f[1], f[2]); }
  if (v == "IDRANGES") {
    if (f.size() != 2 || (f[1] != "start" && f[1] != "continue")) return err("arity");
    string o;
    if (!ucd_lookup_ranges("ids:" + f[1], o, true)) return err("unknown identifier class");
    return ok(o);
  }
  if (v == "READ") {
    if (f.size() != 2) return err("arity");
    return do_read(f[1]);
  }
  if (v == "NOW") {
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
    return ok(std::to_string((long long)ts.tv_sec * 1000 + ts.tv_nsec / 1000000));
  }
  if (v == "MONO") {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return ok(std::to_string((long long)ts.tv_sec * 1000000000LL + ts.tv_nsec));
  }
  if (v == "SLEEP") {
    if (f.size() != 2 || !parse_ll(f[1], a) || a < 0) return err("bad ms");
    struct timespec ts = {(time_t)(a / 1000), (long)(a % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) < 0 && errno == EINTR) {}
    return ok();
  }
  if (v == "PROP") {
    UProperty p;
    if (f.size() != 3 || !parse_ll(f[2], a) || a < 0 || a > 0x10FFFF) return err("arity");
    if (!prop_by_name(f[1], p)) return err("unknown property");
    return ok(std::to_string(u_getIntPropertyValue((UChar32)a, p)));
  }
  if (v == "PROPVAL") {
    UProperty p;
    if (f.size() != 3) return err("arity");
    if (!prop_by_name(f[1], p)) return err("unknown property");
    int32_t r = u_getPropertyValueEnum(p, f[2].c_str());
    if (r == UCHAR_INVALID_CODE) return err("unknown value");
    return ok(std::to_string(r));
  }
  if (v == "PROPNAME") {
    UProperty p;
    if (f.size() != 3 || !parse_ll(f[2], a)) return err("arity");
    if (!prop_by_name(f[1], p)) return err("unknown property");
    const char *n = u_getPropertyValueName(p, (int32_t)a, U_LONG_PROPERTY_NAME);
    if (!n) return err("unknown value");
    return ok(n);
  }
  if (v == "SCX") {
    if (f.size() != 2 || !parse_ll(f[1], a) || a < 0 || a > 0x10FFFF) return err("arity");
    UScriptCode sc[64];
    UErrorCode ec = U_ZERO_ERROR;
    int32_t n = uscript_getScriptExtensions((UChar32)a, sc, 64, &ec);
    if (U_FAILURE(ec)) return err(ascii_err(ec));
    string o;
    for (int32_t i = 0; i < n; i++) { if (i) o += ' '; o += std::to_string((int)sc[i]); }
    return ok(o);
  }
  if (v == "SCASE") {
    if (f.size() != 3 || !parse_ll(f[2], a) || a < 0 || a > 0x10FFFF) return err("arity");
    UChar32 c = (UChar32)a, r;
    if (f[1] == "upper") r = u_toupper(c);
    else if (f[1] == "lower") r = u_tolower(c);
    else if (f[1] == "title") r = u_totitle(c);
    else if (f[1] == "fold") r = u_foldCase(c, U_FOLD_CASE_DEFAULT);
    else return err("bad case kind");
    return ok(std::to_string(r));
  }
  if (v == "lower" || v == "upper") {
    if (f.size() != 2) return err("arity");
    return do_case(v, f[1], "");
  }
  if (v == "normalize") {
    if (f.size() != 3) return err("arity");
    return do_norm(f[1], f[2]);
  }
  if (v == "collate") {
    if (f.size() != 3) return err("arity");
    vector<UChar> x, y;
    if (!unhexu(f[1], x) || !unhexu(f[2], y)) return err("bad hex utf16");
    static icu::Collator *c = nullptr;
    UErrorCode ec = U_ZERO_ERROR;
    if (!c) {
      c = icu::Collator::createInstance(icu::Locale::getRoot(), ec);
      if (U_FAILURE(ec)) return err(ascii_err(ec));
      c->setAttribute(UCOL_NORMALIZATION_MODE, UCOL_ON, ec);
    }
    UCollationResult r = c->compare(x.data(), (int32_t)x.size(), y.data(), (int32_t)y.size(), ec);
    if (U_FAILURE(ec)) return err(ascii_err(ec));
    return ok(r == UCOL_LESS ? "-1" : r == UCOL_GREATER ? "1" : "0");
  }
  if (v == "CASE") {
    if (f.size() < 3 || f.size() > 4) return err("arity");
    return do_case(f[1], f[2], f.size() == 4 ? f[3] : "");
  }
  if (v == "NORM") {
    if (f.size() != 3) return err("arity");
    return do_norm(f[1], f[2]);
  }
  if (v == "TZDEFAULT") {
    std::unique_ptr<icu::TimeZone> z(icu::TimeZone::createDefault());
    icu::UnicodeString id, canon;
    z->getID(id);
    UErrorCode ec = U_ZERO_ERROR;
    icu::TimeZone::getCanonicalID(id, canon, ec);
    if (U_FAILURE(ec)) canon = id;
    string o;
    canon.toUTF8String(o);
    return ok(o);
  }
  if (v == "TZCANON") {
    if (f.size() != 2) return err("arity");
    return do_tzcanon(f[1]);
  }
  if (v == "TZOFF" || v == "TZLOCAL") {
    if (f.size() != 3 || !parse_ll(f[2], a)) return err("arity");
    string why;
    std::unique_ptr<icu::TimeZone> z(get_zone(f[1], why));
    if (!z) return err(why.c_str());
    UErrorCode ec = U_ZERO_ERROR;
    if (v == "TZOFF") {
      int32_t raw, dst;
      z->getOffset((UDate)a, false, raw, dst, ec);
      if (U_FAILURE(ec)) return err(ascii_err(ec));
      return ok(std::to_string((long long)raw + dst));
    }
    int32_t r1, d1, r2, d2;
    icu::BasicTimeZone *bz = dynamic_cast<icu::BasicTimeZone *>(z.get());
    if (!bz) return err("no local-time support");
    bz->getOffsetFromLocal((UDate)a, UCAL_TZ_LOCAL_FORMER, UCAL_TZ_LOCAL_FORMER, r1, d1, ec);
    bz->getOffsetFromLocal((UDate)a, UCAL_TZ_LOCAL_LATTER, UCAL_TZ_LOCAL_LATTER, r2, d2, ec);
    if (U_FAILURE(ec)) return err(ascii_err(ec));
    return ok(std::to_string((long long)r1 + d1) + " " + std::to_string((long long)r2 + d2));
  }
  return err("unknown verb");
}

static bool write_all(int fd, const string &s) {
  size_t o = 0;
  while (o < s.size()) {
    ssize_t n = write(fd, s.data() + o, s.size() - o);
    if (n < 0) { if (errno == EINTR) continue; return false; }
    o += (size_t)n;
  }
  return true;
}

int main() {
  signal(SIGPIPE, SIG_IGN);
  signal(SIGTERM, on_signal);
  signal(SIGINT, on_signal);
  signal(SIGHUP, on_signal);
  atexit(cleanup);
  const char *tmp = getenv("TMPDIR");
  string tpl = string(tmp && *tmp ? tmp : "/tmp") + "/jsawk-host.XXXXXX";
  vector<char> tb(tpl.begin(), tpl.end());
  tb.push_back(0);
  if (!mkdtemp(tb.data())) { fprintf(stderr, "jsawk-host: mkdtemp: %s\n", strerror(errno)); return 2; }
  g_dir = tb.data();
  if (g_dir[0] != '/') {
    char *rp = realpath(g_dir.c_str(), nullptr);
    if (rp) { g_dir = rp; free(rp); }
  }
  g_fifo = g_dir + "/req";
  if (mkfifo(g_fifo.c_str(), 0600) < 0) { fprintf(stderr, "jsawk-host: mkfifo: %s\n", strerror(errno)); return 2; }
  int fd = open(g_fifo.c_str(), O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  if (fd < 0) { fprintf(stderr, "jsawk-host: open: %s\n", strerror(errno)); return 2; }
  g_reply = g_fifo + ".reply";
  if (mkfifo(g_reply.c_str(), 0600) < 0) return 2;
  if (!write_all(STDOUT_FILENO, g_fifo + "\n")) return 2;
  close(STDOUT_FILENO);
  pid_t ppid = getppid();

  string buf;
  char chunk[1 << 16];
  bool quit = false;
  while (!quit) {
    struct pollfd p = {fd, POLLIN, 0};
    int r = poll(&p, 1, 1000);
    if (r < 0) { if (errno == EINTR) continue; return 2; }
    if (r == 0) { if (getppid() != ppid) return 0; continue; }
    ssize_t n = read(fd, chunk, sizeof chunk);
    if (n < 0) { if (errno == EAGAIN || errno == EINTR) continue; return 2; }
    if (n == 0) break;  // writer closed: EOF
    buf.append(chunk, (size_t)n);
    size_t pos;
    size_t start = 0;
    while ((pos = buf.find('\n', start)) != string::npos) {
      string line = buf.substr(start, pos - start);
      start = pos + 1;
      vector<string> f;
      size_t s = 0;
      for (;;) {
        size_t t = line.find('\t', s);
        if (t == string::npos) { f.push_back(line.substr(s)); break; }
        f.push_back(line.substr(s, t - s));
        s = t + 1;
      }
      Reply rep;
      if (f[0] == "QUIT") { rep = ok(); quit = true; }
      else rep = handle(f);
      string out = (rep.ok ? "OK\t" : "ERR\t") + rep.data + "\n";
      // Avoid waiting forever if the requester exits before opening its
      // reply endpoint. POLLHUP on the request FIFO signals that exit.
      int writer;
      while ((writer = open(g_reply.c_str(), O_WRONLY | O_NONBLOCK | O_CLOEXEC)) < 0) {
        if (errno == EINTR) continue;
        if (errno != ENXIO) return 2;
        struct pollfd peer = {fd, 0, 0};
        if (poll(&peer, 1, 1) > 0) return 2;
      }
      if (fcntl(writer, F_SETFL, 0) < 0 || !write_all(writer, out)) return 2;
      close(writer);
      if (quit) break;
    }
    buf.erase(0, start);
  }
  close(fd);
  return 0;
}
