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
