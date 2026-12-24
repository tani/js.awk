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
