# In-process service boundary. Requests use the same tab-separated primitive
# protocol as the former helper, but dispatch to the generated Unicode and
# timezone data plus a pure-AWK clock. host_error is empty on success.

function host_request(request,    f,n,r,id,path) {
    host_error = ""
    n = split(request, f, "\t")
    if (n < 1 || f[1] == "") { host_error = "empty request"; return "" }
    if (f[1] == "IDRANGES") {
        if (n < 2 || (f[2] != "start" && f[2] != "continue")) { host_error = "bad identifier class"; return "" }
        r = ucd_idranges(f[2])
        if (r == "\001" || length(r) == 0) { host_error = "unknown identifier class"; return "" }
        return r
    }
    if (f[1] == "RXPROP") {
        if (n < 3) { host_error = "bad RXPROP request"; return "" }
        r = ucd_rxprop(unhex(f[2]), unhex(f[3]))
        if (r == "\001") { host_error = "invalid property"; return "" }
        return r
    }
    if (f[1] == "RXSTR") {
        if (n < 2) { host_error = "bad RXSTR request"; return "" }
        r = ucd_rxstr(unhex(f[2]))
        if (r == "\001") { host_error = "invalid property value"; return "" }
        return r
    }
    if (f[1] == "RXCLOSE") {
        if (n < 3) { host_error = "bad RXCLOSE request"; return "" }
        r = ucd_rxclose(f[2], f[3])
        if (r == "\001") { host_error = "invalid range set"; return "" }
        return r
    }
    if (f[1] == "upper" || f[1] == "lower") {
        if (n < 2) { host_error = "bad case request"; return "" }
        r = ucd_case_convert(f[1], f[2])
        if (r == "\001") { host_error = "case conversion failed"; return "" }
        return r
    }
    if (f[1] == "normalize") {
        if (n < 3) { host_error = "bad normalize request"; return "" }
        r = ucd_normalize(f[2], f[3])
        if (r == "\001") { host_error = "normalization failed"; return "" }
        return r
    }
    if (f[1] == "collate") {
        if (n < 3) { host_error = "bad collate request"; return "" }
        r = ucd_collate(f[2], f[3])
        if (r == "\001") { host_error = "collation failed"; return "" }
        return r
    }
    if (f[1] == "TZDEFAULT") {
        r = tz_default()
        if (length(r) == 0) { host_error = "default time zone unavailable"; return "" }
        return r
    }
    if (f[1] == "TZCANON") {
        if (n < 2) { host_error = "bad TZCANON request"; return "" }
        id = unhex(f[2])
        if (id == "") { host_error = "empty time zone id"; return "" }
        r = tz_canon(id)
        if (length(r) == 0) { host_error = "unknown time zone"; return "" }
        return r
    }
    if (f[1] == "TZOFF" || f[1] == "TZLOCAL") {
        if (n < 3) { host_error = "bad time zone request"; return "" }
        id = unhex(f[2])
        if (f[1] == "TZOFF") r = tz_offset_ms(id, f[3])
        else r = tz_local_offsets(id, f[3])
        if (length(r) == 0) { host_error = "unknown time zone"; return "" }
        return r
    }
    if (f[1] == "NOW") return svc_now_ms()
    if (f[1] == "MONO") return svc_mono_ns()
    if (f[1] == "SLEEP") {
        if (n < 2 || f[2] !~ /^[0-9]+$/) { host_error = "bad ms"; return "" }
        svc_sleep_ms(f[2] + 0)
        return ""
    }
    if (f[1] == "READ") {
        path = n >= 2 ? unhex(f[2]) : ""
        if (index(path, "\000")) { host_error = "NUL in path"; return "" }
        r = read_bytes(path)
        if (host_error != "") return ""
        return hex(r)
    }
    host_error = "unknown verb"
    return ""
}

# ---------------------------------------------------------------- clock

function svc_clock_init() {
    if (!SvcClockReady) {
        SvcClockReady = 1
        SvcLogical = 0
        SvcMono = 0
        SvcSleepMs = 0
        SvcLastNow = 0
    }
}
function svc_now_ms(    sec,ms) {
    svc_clock_init()
    srand()
    sec = srand()
    SvcLogical++
    ms = sec * 1000 + SvcLogical + SvcSleepMs
    if (ms < SvcLastNow) ms = SvcLastNow
    SvcLastNow = ms
    return sprintf("%.0f", ms)
}
function svc_mono_ns() {
    svc_clock_init()
    SvcMono += 1000000
    return sprintf("%.0f", SvcMono + SvcSleepMs * 1000000)
}
function svc_sleep_ms(ms) {
    svc_clock_init()
    if (!(ms > 0)) return 0
    SvcSleepMs += ms
    return 0
}
