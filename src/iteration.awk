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
