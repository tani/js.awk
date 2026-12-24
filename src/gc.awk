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
